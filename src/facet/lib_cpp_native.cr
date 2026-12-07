module Facet
  {% if flag?(:darwin) %}
    @[Link(ldflags: "#{__DIR__}/../../ext/meshoptimizer/libmeshoptimizer.a #{__DIR__}/../../ext/basisu/libfacet_basisu.a -lc++")]
  {% else %}
    @[Link(ldflags: "#{__DIR__}/../../ext/meshoptimizer/libmeshoptimizer.a #{__DIR__}/../../ext/basisu/libfacet_basisu.a -lstdc++ -lpthread")]
  {% end %}
  lib LibCppNative
  end
end
