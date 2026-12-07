require "json"

module Facet
  module Diff
    struct MetricDelta
      include JSON::Serializable

      getter before : Int64
      getter after : Int64
      getter delta : Int64
      getter percent : Float64?

      def initialize(@before : Int64, @after : Int64)
        @delta = @after - @before
        @percent = @before > 0 ? ((@delta.to_f64 / @before.to_f64) * 100.0).round(2) : nil
      end
    end

    struct DiffReport
      include JSON::Serializable

      getter before_file : String?
      getter after_file : String?
      getter file_size : MetricDelta
      getter triangles : MetricDelta
      getter vertices : MetricDelta
      getter draw_calls : MetricDelta
      getter meshes : MetricDelta
      getter materials : MetricDelta
      getter textures : MetricDelta
      getter images : MetricDelta
      getter animations : MetricDelta
      getter estimated_vram_bytes : MetricDelta
      getter dimensions_before : Array(Float64)?
      getter dimensions_after : Array(Float64)?
      getter dimensions_delta : Array(Float64)?
      getter nodes_added : Array(String)
      getter nodes_removed : Array(String)
      getter materials_added : Array(String)
      getter materials_removed : Array(String)
      getter animations_added : Array(String)
      getter animations_removed : Array(String)
      getter extensions_added : Array(String)
      getter extensions_removed : Array(String)

      def initialize(
        @before_file : String?,
        @after_file : String?,
        @file_size : MetricDelta,
        @triangles : MetricDelta,
        @vertices : MetricDelta,
        @draw_calls : MetricDelta,
        @meshes : MetricDelta,
        @materials : MetricDelta,
        @textures : MetricDelta,
        @images : MetricDelta,
        @animations : MetricDelta,
        @estimated_vram_bytes : MetricDelta,
        @dimensions_before : Array(Float64)?,
        @dimensions_after : Array(Float64)?,
        @dimensions_delta : Array(Float64)?,
        @nodes_added : Array(String),
        @nodes_removed : Array(String),
        @materials_added : Array(String),
        @materials_removed : Array(String),
        @animations_added : Array(String),
        @animations_removed : Array(String),
        @extensions_added : Array(String),
        @extensions_removed : Array(String),
      )
      end
    end

    def self.compare(before_path : String, after_path : String) : DiffReport
      a = Inspector.inspect(Document.load(before_path, strict: true))
      b = Inspector.inspect(Document.load(after_path, strict: true))
      compare_reports(a, b)
    end

    def self.compare_reports(a : Inspector::Report, b : Inspector::Report) : DiffReport
      dims_delta = if (da = a.dimensions) && (db = b.dimensions) && da.size >= 3 && db.size >= 3
                     [
                       (db[0] - da[0]).round(4),
                       (db[1] - da[1]).round(4),
                       (db[2] - da[2]).round(4),
                     ]
                   end

      nodes_added, nodes_removed = diff_names(a.node_names, b.node_names)
      mats_added, mats_removed = diff_names(a.material_names, b.material_names)

      anim_a = a.animation_summaries.compact_map(&.name)
      anim_b = b.animation_summaries.compact_map(&.name)
      anims_added, anims_removed = diff_names(anim_a, anim_b)

      ext_added, ext_removed = diff_names(a.extensions_used, b.extensions_used)

      DiffReport.new(
        before_file: a.file,
        after_file: b.file,
        file_size: MetricDelta.new(a.file_size, b.file_size),
        triangles: MetricDelta.new(a.triangles, b.triangles),
        vertices: MetricDelta.new(a.vertices, b.vertices),
        draw_calls: MetricDelta.new(a.draw_calls.to_i64, b.draw_calls.to_i64),
        meshes: MetricDelta.new(a.meshes.to_i64, b.meshes.to_i64),
        materials: MetricDelta.new(a.materials.to_i64, b.materials.to_i64),
        textures: MetricDelta.new(a.textures.to_i64, b.textures.to_i64),
        images: MetricDelta.new(a.images.to_i64, b.images.to_i64),
        animations: MetricDelta.new(a.animations.to_i64, b.animations.to_i64),
        estimated_vram_bytes: MetricDelta.new(
          a.byte_breakdown.total_estimated_vram_bytes,
          b.byte_breakdown.total_estimated_vram_bytes
        ),
        dimensions_before: a.dimensions,
        dimensions_after: b.dimensions,
        dimensions_delta: dims_delta,
        nodes_added: nodes_added,
        nodes_removed: nodes_removed,
        materials_added: mats_added,
        materials_removed: mats_removed,
        animations_added: anims_added,
        animations_removed: anims_removed,
        extensions_added: ext_added,
        extensions_removed: ext_removed
      )
    end

    private def self.diff_names(before : Array(String), after : Array(String)) : {Array(String), Array(String)}
      set_a = before.to_set
      set_b = after.to_set
      added = (set_b - set_a).to_a.sort!
      removed = (set_a - set_b).to_a.sort!
      {added, removed}
    end
  end
end
