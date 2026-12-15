require "json"

module Facet
  module GodotImports
    class GodotImportRule
      include JSON::Serializable

      property match : String?
      property kind : String?
      property compress_mode : Int32?
      property mipmaps : Bool?
      property normal_map : Int32?
      property max_size : Int32?
      property orm_max_size : Int32?
      property extra_params : Hash(String, String)?

      def initialize(
        @match : String? = nil,
        @kind : String? = nil,
        @compress_mode : Int32? = nil,
        @mipmaps : Bool? = nil,
        @normal_map : Int32? = nil,
        @max_size : Int32? = nil,
        @orm_max_size : Int32? = nil,
        @extra_params : Hash(String, String)? = nil,
      )
      end
    end

    class GodotImportConfigFile
      include JSON::Serializable

      property defaults : GodotImportRule?
      property rules : Array(GodotImportRule)?
      property exclude : Array(String)?
      property extensions : Array(String)?

      def initialize(
        @defaults : GodotImportRule? = nil,
        @rules : Array(GodotImportRule)? = nil,
        @exclude : Array(String)? = nil,
        @extensions : Array(String)? = nil,
      )
      end
    end

    struct GodotImportOptions
      getter config_path : String?
      getter? dry_run : Bool
      getter? check : Bool
      getter? fail_unknown : Bool
      getter? prune_orphans : Bool
      getter project_root : String?
      getter jobs : Int32
      getter config : GodotImportConfigFile?

      def initialize(
        @config_path : String? = nil,
        @dry_run : Bool = false,
        @check : Bool = false,
        @fail_unknown : Bool = false,
        @prune_orphans : Bool = false,
        @project_root : String? = nil,
        @jobs : Int32 = Parallel.default_jobs,
        @config : GodotImportConfigFile? = nil,
      )
      end
    end

    struct GodotImportsReport
      include JSON::Serializable

      getter total_files : Int32
      getter modified_files : Int32
      getter modified_paths : Array(String) = [] of String
      getter compliant_files : Int32
      getter unknown_files : Int32
      getter unknown_paths : Array(String)
      getter missing_asset_files : Int32 = 0
      getter missing_asset_paths : Array(String) = [] of String
      getter by_kind : Hash(String, Int32)
      getter size_limits : Hash(String, Int32)
      getter changed_caps : Hash(String, Int32)
      getter orphans_found : Int32
      getter orphans_removed : Int32
      getter orphan_bytes_freed : Int64
      getter duration_ms : Float64

      def initialize(
        @total_files : Int32,
        @modified_files : Int32,
        @compliant_files : Int32,
        @unknown_files : Int32,
        @unknown_paths : Array(String),
        @by_kind : Hash(String, Int32),
        @size_limits : Hash(String, Int32),
        @changed_caps : Hash(String, Int32),
        @orphans_found : Int32,
        @orphans_removed : Int32,
        @orphan_bytes_freed : Int64,
        @duration_ms : Float64,
        @modified_paths : Array(String) = [] of String,
        @missing_asset_files : Int32 = 0,
        @missing_asset_paths : Array(String) = [] of String,
      )
      end
    end

    private record FileOutcome,
      kind : String,
      changed : Bool,
      unknown : Bool,
      rel_path : String,
      size_limit : Int32

    SKIP_DIRS          = Set{".git", ".godot", ".geode-cache", "builds", ".cache", "node_modules", ".shards"}
    DEFAULT_EXTENSIONS = [".png.import", ".webp.import", ".jpg.import", ".jpeg.import", ".tga.import"]
    ORM_REGEX          = /(?:^|[_\-\.])(?:orm|arm|occlusion_roughness_metallic|occlusionroughnessmetallic|roughness|rough|rgh|metallic|metalness|metal|met|ambient_occlusion|ambientocclusion|mixed_ao|mixedao|occlusion|ao)(?:[_\-\.]|$)/
    ORPHAN_REF_REGEX   = /res:\/\/\.godot\/imported\/[^"\r\n,\]]+/

    def self.load_config(path : String) : GodotImportConfigFile
      if !File.exists?(path) || File.directory?(path)
        raise IOError.new("Godot imports config file not found: #{path}")
      end
      GodotImportConfigFile.from_json(File.read(path))
    rescue ex : JSON::Error
      raise ParseError.new("Invalid Godot imports config JSON in #{path}: #{ex.message}")
    end

    def self.run(paths : Array(String), options : GodotImportOptions = GodotImportOptions.new) : GodotImportsReport
      t0 = Time.instant
      cfg = options.config || options.config_path.try { |p| load_config(p) }
      proj_root = resolve_project_root(paths, options.project_root)

      allowed_suffixes = if cfg && (exts = cfg.extensions) && !exts.empty?
                           exts.map do |e|
                             le = e.downcase
                             if le.ends_with?(".import")
                               le.starts_with?('.') ? le : ".#{le}"
                             elsif le.starts_with?('.')
                               "#{le}.import"
                             else
                               ".#{le}.import"
                             end
                           end
                         else
                           DEFAULT_EXTENSIONS
                         end

      import_files = discover_import_files(paths, allowed_suffixes)
      dry_or_check = options.dry_run? || options.check?

      outcomes = Parallel.map(import_files, jobs: options.jobs) do |imp_path|
        process_import_file(imp_path, proj_root, cfg, dry_or_check)
      end

      modified = 0
      modified_paths = [] of String
      compliant = 0
      unknown = 0
      unknown_paths = [] of String
      missing_assets = 0
      missing_asset_paths = [] of String
      by_kind = Hash(String, Int32).new(0)
      size_limits = Hash(String, Int32).new(0)
      changed_caps = Hash(String, Int32).new(0)

      outcomes.each do |res|
        next if res.kind == "excluded" || res.kind == "ignore"
        if res.kind == "missing_asset"
          missing_assets += 1
          missing_asset_paths << res.rel_path
          next
        end
        if res.unknown
          unknown += 1
          unknown_paths << res.rel_path
          next
        end
        by_kind[res.kind] += 1
        cap_key = res.size_limit.to_s
        size_limits[cap_key] += 1
        if res.changed
          modified += 1
          modified_paths << res.rel_path
          by_kind["#{res.kind}_changed"] += 1
          changed_caps[cap_key] += 1
        else
          compliant += 1
          by_kind["#{res.kind}_ok"] += 1
        end
      end

      modified_paths.sort!
      unknown_paths.sort!
      missing_asset_paths.sort!

      orphans_found = 0
      orphans_removed = 0
      orphan_bytes_freed = 0_i64
      if options.prune_orphans?
        orphans_found, orphans_removed, orphan_bytes_freed = prune_orphan_ctex(proj_root, dry_or_check)
      end

      duration_ms = (Time.instant - t0).total_milliseconds.round(2)
      GodotImportsReport.new(
        total_files: import_files.size,
        modified_files: modified,
        compliant_files: compliant,
        unknown_files: unknown,
        unknown_paths: unknown_paths,
        by_kind: by_kind,
        size_limits: size_limits,
        changed_caps: changed_caps,
        orphans_found: orphans_found,
        orphans_removed: orphans_removed,
        orphan_bytes_freed: orphan_bytes_freed,
        duration_ms: duration_ms,
        modified_paths: modified_paths,
        missing_asset_files: missing_assets,
        missing_asset_paths: missing_asset_paths
      )
    end

    private def self.process_import_file(
      imp_path : String,
      proj_root : String,
      cfg : GodotImportConfigFile?,
      dry_or_check : Bool,
    ) : FileOutcome
      rel_no_slash = relative_posix(imp_path, proj_root)
      rel_posix = "/" + rel_no_slash.lstrip('/')

      if cfg && (global_ex = cfg.exclude)
        if global_ex.any? { |pat| Glob.match?(pat, rel_posix) }
          return FileOutcome.new("excluded", false, false, rel_no_slash, 0)
        end
      end

      rule = resolve_rule(rel_posix, cfg)
      raw_kind = rule.kind
      if raw_kind == "ignore"
        return FileOutcome.new("ignore", false, false, rel_no_slash, 0)
      end

      asset_path = imp_path.ends_with?(".import") ? imp_path[0...(imp_path.size - ".import".size)] : imp_path
      unless File.file?(asset_path)
        return FileOutcome.new("missing_asset", false, false, rel_no_slash, 0)
      end

      if raw_kind.nil?
        return FileOutcome.new("unknown", false, true, rel_no_slash, 0)
      end

      bn_lower = File.basename(rel_posix).downcase
      effective_kind = if raw_kind == "3d_auto"
                         is_norm = bn_lower.includes?("normal") ||
                                   bn_lower.includes?("_nrm") ||
                                   bn_lower.includes?("-nrm") ||
                                   /(?:^|[_\-\/])nor(?:_gl|_dx|_|\.|$)/.matches?(bn_lower)
                         if is_norm
                           "3d_normal"
                         elsif ORM_REGEX.matches?(bn_lower)
                           "3d_orm"
                         else
                           "3d_color"
                         end
                       else
                         raw_kind
                       end

      targets, size_limit = compute_targets(effective_kind, bn_lower, asset_path, rule)
      orig = File.read(imp_path)
      updated, changed = update_params_section(orig, targets)

      if changed && !dry_or_check
        FS.atomic_write(imp_path, updated.to_slice)
      end

      FileOutcome.new(effective_kind, changed, false, rel_no_slash, size_limit)
    end

    private def self.compute_targets(
      kind : String,
      bn_lower : String,
      asset_path : String,
      rule : GodotImportRule,
    ) : {Hash(String, String), Int32}
      targets = Hash(String, String).new
      if kind == "2d_ui"
        mode = rule.compress_mode || 0
        norm = rule.normal_map || 0
        mips = rule.mipmaps == true ? "true" : "false"
        targets["compress/mode"] = mode.to_s
        targets["compress/normal_map"] = norm.to_s
        targets["mipmaps/generate"] = mips
        targets["process/size_limit"] = "0"
        targets["detect_3d/compress_to"] = "0"
        targets["process/fix_alpha_border"] = "true"
        size_limit = 0
      else
        is_norm = (kind == "3d_normal")
        is_orm = (kind == "3d_orm") || (!is_norm && ORM_REGEX.matches?(bn_lower))
        cap = rule.max_size || 0
        if is_orm
          if orm_cap = rule.orm_max_size
            cap = cap > 0 ? {cap, orm_cap}.min : orm_cap
          end
        end

        w, h = read_image_dims(asset_path)
        native_max = {w, h}.max
        size_limit = (cap > 0 && native_max > cap) ? cap : 0

        mode = rule.compress_mode || 2
        norm = rule.normal_map || (is_norm ? 1 : 0)
        mips = (rule.mipmaps == false) ? "false" : "true"

        targets["compress/mode"] = mode.to_s
        targets["compress/normal_map"] = norm.to_s
        targets["mipmaps/generate"] = mips
        targets["process/size_limit"] = size_limit.to_s
        targets["process/normal_map_invert_y"] = "false" if is_norm
      end

      if extra = rule.extra_params
        extra.each do |k, v|
          targets[k] = v
        end
      end

      {targets, size_limit}
    end

    private def self.read_image_dims(asset_path : String) : {Int32, Int32}
      # Fast header read for PNG IHDR (first 64 bytes)
      header = Bytes.new(64)
      read_n = File.open(asset_path, "rb", &.read(header))
      info = ImageInfo.inspect(header[0, read_n], fallback_mime: ImageInfo.mime_for_extension(File.extname(asset_path)))
      if (w = info.width) && (h = info.height) && w > 0 && h > 0
        return {w, h}
      end
      # Fallback to full file inspection for JPEG/EXIF/WebP extended chunks
      full = File.open(asset_path, "rb", &.getb_to_end)
      info2 = ImageInfo.inspect(full, fallback_mime: ImageInfo.mime_for_extension(File.extname(asset_path)))
      if (w2 = info2.width) && (h2 = info2.height) && w2 > 0 && h2 > 0
        return {w2, h2}
      end
      raise ParseError.new("Unable to read image dimensions from #{asset_path}")
    end

    def self.update_params_section(text : String, targets : Hash(String, String)) : {String, Bool}
      return {text, false} if targets.empty?

      in_params = false
      saw_params = false
      found_keys = Set(String).new
      changed = false
      ends_with_newline = true
      out = String::Builder.new(text.bytesize + 64)

      i = 0
      len = text.bytesize
      while i < len
        line_start = i
        while i < len && text.byte_at(i) != 10_u8 # '\n'
          i += 1
        end
        if i < len && text.byte_at(i) == 10_u8
          i += 1
        end
        line = text.byte_slice(line_start, i - line_start)
        newline = if line.ends_with?("\r\n")
                    "\r\n"
                  elsif line.ends_with?("\n")
                    "\n"
                  else
                    ""
                  end
        stripped = line.strip

        if stripped.starts_with?('[') && stripped.ends_with?(']')
          if in_params
            targets.each do |k, v|
              unless found_keys.includes?(k)
                unless ends_with_newline
                  out << '\n'
                  ends_with_newline = true
                end
                out << k << '=' << v << '\n'
                changed = true
              end
            end
          end
          in_params = (stripped == "[params]")
          saw_params = true if in_params
          out << line
          ends_with_newline = !newline.empty?
          next
        end

        if in_params && !stripped.starts_with?(';')
          if eq_idx = stripped.index('=')
            key = stripped[0...eq_idx].strip
            cur_val = stripped[(eq_idx + 1)..].strip
            if want_val = targets[key]?
              found_keys << key
              if cur_val != want_val
                out << key << '=' << want_val << newline
                ends_with_newline = !newline.empty?
                changed = true
                next
              end
            end
          end
        end

        out << line
        ends_with_newline = !newline.empty?
      end

      if in_params
        targets.each do |k, v|
          unless found_keys.includes?(k)
            unless ends_with_newline
              out << '\n'
              ends_with_newline = true
            end
            out << k << '=' << v << '\n'
            changed = true
          end
        end
      elsif !saw_params
        out << '\n' unless ends_with_newline
        out << '\n' unless text.empty? || text.ends_with?("\n\n") || text.ends_with?("\r\n\r\n")
        out << "[params]\n"
        targets.each do |k, v|
          out << k << '=' << v << '\n'
        end
        changed = true
      end

      {out.to_s, changed}
    end

    private def self.resolve_rule(rel_posix : String, cfg : GodotImportConfigFile?) : GodotImportRule
      merged = GodotImportRule.new
      return merged unless cfg
      if defs = cfg.defaults
        apply_rule(merged, defs)
      end
      if rules = cfg.rules
        rules.each do |r|
          if pat = r.match
            if Glob.match?(pat, rel_posix)
              apply_rule(merged, r)
            end
          end
        end
      end
      merged
    end

    private def self.apply_rule(dst : GodotImportRule, src : GodotImportRule) : Nil
      dst.kind = src.kind unless src.kind.nil?
      dst.compress_mode = src.compress_mode unless src.compress_mode.nil?
      dst.mipmaps = src.mipmaps unless src.mipmaps.nil?
      dst.normal_map = src.normal_map unless src.normal_map.nil?
      dst.max_size = src.max_size unless src.max_size.nil?
      dst.orm_max_size = src.orm_max_size unless src.orm_max_size.nil?
      if extra = src.extra_params
        cur = dst.extra_params ||= Hash(String, String).new
        extra.each { |k, v| cur[k] = v }
      end
    end

    private def self.resolve_project_root(paths : Array(String), explicit_root : String?) : String
      if er = explicit_root
        return Path[er].expand.to_s
      end
      seed = paths.first? ? Path[paths[0]].expand : Path[Dir.current].expand
      cur = File.directory?(seed.to_s) ? seed : seed.parent
      loop do
        if File.file?(File.join(cur.to_s, "project.godot"))
          return cur.to_s
        end
        parent = cur.parent
        break if parent == cur
        cur = parent
      end
      Path[Dir.current].expand.to_s
    end

    private def self.relative_posix(file_path : String, proj_root : String) : String
      abs = Path[file_path].expand.to_s.gsub('\\', '/')
      root_abs = Path[proj_root].expand.to_s.gsub('\\', '/').chomp('/')
      prefix = "#{root_abs}/"
      matched = {% if flag?(:win32) %}
                  abs.downcase.starts_with?(prefix.downcase)
                {% else %}
                  abs.starts_with?(prefix)
                {% end %}
      matched ? abs[prefix.size..] : abs
    end

    private def self.discover_import_files(paths : Array(String), suffixes : Array(String)) : Array(String)
      found = Set(String).new
      paths.each do |path|
        raise IOError.new("Path not found: #{path}") unless File.exists?(path)
        if File.directory?(path)
          walk_imports(path, suffixes, found)
        else
          lp = path.downcase
          if suffixes.any? { |sfx| lp.ends_with?(sfx) }
            found << path
          end
        end
      end
      found.to_a.sort!
    end

    private def self.walk_imports(dir : String, suffixes : Array(String), found : Set(String)) : Nil
      FS.walk_dir(dir, skip_dirs: SKIP_DIRS, skip_dotfiles: true) do |full, entry|
        le = entry.downcase
        if suffixes.any? { |sfx| le.ends_with?(sfx) }
          found << full
        end
      end
    end

    private def self.prune_orphan_ctex(proj_root : String, dry_or_check : Bool) : {Int32, Int32, Int64}
      imported_dir = File.join(proj_root, ".godot", "imported")
      return {0, 0, 0_i64} unless Dir.exists?(imported_dir)

      referenced = Set(String).new
      all_imports = Set(String).new
      walk_imports(proj_root, [".import"], all_imports)

      all_imports.each do |imp|
        txt = File.read(imp)
        txt.scan(ORPHAN_REF_REGEX) do |md|
          uri = md[0]
          referenced << uri
          if md5_match = /\A(res:\/\/\.godot\/imported\/.+-[0-9a-f]{32})\./i.match(uri)
            referenced << "#{md5_match[1]}.md5"
          end
        end
      end

      orphans_found = 0
      orphans_removed = 0
      bytes_freed = 0_i64

      Dir.each_child(imported_dir) do |entry|
        next if entry.starts_with?('.')
        full = File.join(imported_dir, entry)
        next unless File.file?(full)
        res_uri = "res://.godot/imported/#{entry}"
        unless referenced.includes?(res_uri)
          orphans_found += 1
          sz = File.size(full).to_i64
          bytes_freed += sz
          unless dry_or_check
            File.delete?(full)
            orphans_removed += 1
          end
        end
      end

      {orphans_found, orphans_removed, bytes_freed}
    end
  end
end
