module Facet
  {% if flag?(:win32) %}
    @[Link(ldflags: "\"#{__DIR__}/../../ext/meshoptimizer/meshoptimizer.lib\" \"#{__DIR__}/../../ext/basisu/facet_basisu.lib\"")]
  {% elsif flag?(:darwin) %}
    @[Link(ldflags: "#{__DIR__}/../../ext/meshoptimizer/libmeshoptimizer.a #{__DIR__}/../../ext/basisu/libfacet_basisu.a -lc++")]
  {% else %}
    @[Link(ldflags: "#{__DIR__}/../../ext/meshoptimizer/libmeshoptimizer.a #{__DIR__}/../../ext/basisu/libfacet_basisu.a -lstdc++ -lpthread")]
  {% end %}
  lib LibCppNative
  end
end
