require "json"

module Facet
  module Transforms
    struct NormalizeOptions
      getter? center : Bool
      getter? ground : Bool
      getter scale_to : Float64?
      getter preset : String?

      def initialize(
        @center : Bool = true,
        @ground : Bool = false,
        @scale_to : Float64? = nil,
        @preset : String? = nil,
      )
      end
    end

    struct NormalizeReport
      include JSON::Serializable

      getter original_min : Array(Float64)?
      getter original_max : Array(Float64)?
      getter new_min : Array(Float64)?
      getter new_max : Array(Float64)?
      getter scale_factor : Float64
      getter translation : Array(Float64)
      @[JSON::Field(emit_null: false)]
      getter rotation : Array(Float64)? = nil
      @[JSON::Field(emit_null: false)]
      getter preset : String? = nil
      @[JSON::Field(emit_null: false)]
      getter tangents_valid : Bool? = nil
      getter missing_tangents : Int32 = 0

      def initialize(
        @original_min : Array(Float64)?,
        @original_max : Array(Float64)?,
        @new_min : Array(Float64)?,
        @new_max : Array(Float64)?,
        @scale_factor : Float64,
        @translation : Array(Float64),
        @rotation : Array(Float64)? = nil,
        @preset : String? = nil,
        @tangents_valid : Bool? = nil,
        @missing_tangents : Int32 = 0,
      )
      end
    end

    module Normalize
      def self.apply(doc : Document, options : NormalizeOptions = NormalizeOptions.new) : NormalizeReport
        preset = options.preset.try(&.strip.downcase)
        if preset && !preset.empty? && !{"gltf", "ue5"}.includes?(preset)
          raise ValidationError.new("Unsupported normalize preset '#{options.preset}' (expected gltf or ue5)")
        end
        ue5_preset = preset == "ue5"

        before = DocumentMetrics.summarize(doc, compute_bounds: true)
        bmin = before.bounds_min
        bmax = before.bounds_max

        unless bmin && bmax && bmin.size >= 3 && bmax.size >= 3
          return NormalizeReport.new(
            original_min: nil,
            original_max: nil,
            new_min: nil,
            new_max: nil,
            scale_factor: ue5_preset ? UE5::CM_PER_METER : 1.0,
            translation: [0.0, 0.0, 0.0],
            rotation: ue5_preset ? UE5::Z_UP_X_FWD_QUAT.dup : nil,
            preset: preset
          )
        end

        dx = bmax[0] - bmin[0]
        dy = bmax[1] - bmin[1]
        dz = bmax[2] - bmin[2]
        max_extent = {dx, dy, dz}.max

        base_scale = if target = options.scale_to
                       max_extent > 0.0 ? (target / max_extent) : 1.0
                     else
                       1.0
                     end
        scale_factor = ue5_preset ? (base_scale * UE5::CM_PER_METER) : base_scale

        cx = (bmin[0] + bmax[0]) * 0.5
        cy = (bmin[1] + bmax[1]) * 0.5
        cz = (bmin[2] + bmax[2]) * 0.5

        tx = options.center? ? (-cx * scale_factor) : 0.0
        tz = options.center? ? (-cz * scale_factor) : 0.0
        ty = if options.ground?
               -bmin[1] * scale_factor
             elsif options.center?
               -cy * scale_factor
             else
               0.0
             end

        rotation = ue5_preset ? UE5::Z_UP_X_FWD_QUAT.dup : nil
        translation = if ue5_preset
                        [tz, tx, ty]
                      else
                        [tx, ty, tz]
                      end
        scale_vec = [scale_factor, scale_factor, scale_factor]

        wrap_scene_roots(doc.root, translation, scale_vec, rotation)

        tangents_valid : Bool? = nil
        missing_tangents = 0
        if ue5_preset
          tan_issues = [] of Checker::Issue
          Checker.validate_tangent_attributes(doc, tan_issues, require_presence: true)
          tangents_valid = tan_issues.none? { |i| i.severity == "error" }
          missing_tangents = tan_issues.count { |i| i.code == "ASSERT_REQUIRE_TANGENTS" }
        end

        after = DocumentMetrics.summarize(doc, compute_bounds: true)
        NormalizeReport.new(
          original_min: bmin,
          original_max: bmax,
          new_min: after.bounds_min,
          new_max: after.bounds_max,
          scale_factor: scale_factor,
          translation: translation,
          rotation: rotation,
          preset: preset,
          tangents_valid: tangents_valid,
          missing_tangents: missing_tangents
        )
      end

      private def self.wrap_scene_roots(
        root : Schema::Root,
        translation : Array(Float64),
        scale : Array(Float64),
        rotation : Array(Float64)? = nil,
      ) : Nil
        nodes = root.nodes
        return if nodes.nil? || nodes.empty?

        scenes = root.scenes
        if scenes.nil? || scenes.empty?
          is_child = Set(Int32).new
          nodes.each { |node| node.children.try(&.each { |child| is_child << child }) }
          root_nodes = (0...nodes.size).reject { |i| is_child.includes?(i) }
          return if root_nodes.empty?

          wrapper = Schema::Node.new(
            name: "FacetNormalizedRoot",
            children: root_nodes,
            translation: translation,
            rotation: rotation,
            scale: scale
          )
          nodes << wrapper
          wrapper_idx = nodes.size - 1
          root.scenes = [Schema::Scene.new(nodes: [wrapper_idx])]
          root.scene = 0
          return
        end

        used_as_child = Set(Int32).new
        nodes.each { |node| node.children.try(&.each { |child| used_as_child << child }) }
        wrapper_for_key = Hash(String, Int32).new

        scenes.each do |scene|
          sc_nodes = scene.nodes
          next if sc_nodes.nil? || sc_nodes.empty?

          key = sc_nodes.join(",")
          if existing = wrapper_for_key[key]?
            scene.nodes = [existing]
            next
          end

          # Ensure no node ends up with two parents if scenes overlap partially
          valid_children = sc_nodes.reject { |id| used_as_child.includes?(id) }
          next if valid_children.empty?

          valid_children.each { |id| used_as_child << id }
          wrapper = Schema::Node.new(
            name: "FacetNormalizedRoot",
            children: valid_children,
            translation: translation,
            rotation: rotation,
            scale: scale
          )
          nodes << wrapper
          wrapper_idx = nodes.size - 1
          wrapper_for_key[key] = wrapper_idx
          scene.nodes = [wrapper_idx]
        end
      end
    end
  end
end
