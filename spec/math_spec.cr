require "./spec_helper"

describe Facet::Math do
  it "performs Vec3 operations" do
    a = Facet::Math::Vec3.new(1.0, 2.0, 3.0)
    b = Facet::Math::Vec3.new(4.0, -1.0, 2.0)

    (a + b).should eq(Facet::Math::Vec3.new(5.0, 1.0, 5.0))
    (a - b).should eq(Facet::Math::Vec3.new(-3.0, 3.0, 1.0))
    (a * 2.0).should eq(Facet::Math::Vec3.new(2.0, 4.0, 6.0))
    a.dot(b).should eq(8.0)
    Facet::Math::Vec3.new(3.0, 4.0, 0.0).length.should eq(5.0)
  end

  it "transforms points with TRS Mat4 and 90-degree Z rotation" do
    # 90 deg around Z: sin(45) = sqrt(2)/2, cos(45) = sqrt(2)/2
    s = Math.sqrt(2.0) / 2.0
    rot = Facet::Math::Quat.new(0.0, 0.0, s, s)
    mat = Facet::Math::Mat4.from_trs(
      Facet::Math::Vec3.new(10.0, 0.0, 0.0),
      rot,
      Facet::Math::Vec3.new(2.0, 2.0, 2.0)
    )

    # (1, 0, 0) * scale(2) -> (2, 0, 0) -> rotZ(90) -> (0, 2, 0) -> + (10, 0, 0) = (10, 2, 0)
    p = mat.transform_point(Facet::Math::Vec3.new(1.0, 0.0, 0.0))
    p.x.should be_close(10.0, 1e-9)
    p.y.should be_close(2.0, 1e-9)
    p.z.should be_close(0.0, 1e-9)
  end

  it "computes and transforms AABB" do
    box = Facet::Math::AABB.empty
      .expand(Facet::Math::Vec3.new(0.0, 0.0, 0.0))
      .expand(Facet::Math::Vec3.new(1.0, 2.0, 3.0))

    box.empty?.should be_false
    box.size.should eq(Facet::Math::Vec3.new(1.0, 2.0, 3.0))
    box.center.should eq(Facet::Math::Vec3.new(0.5, 1.0, 1.5))

    mat = Facet::Math::Mat4.from_trs(
      Facet::Math::Vec3.new(5.0, -1.0, 2.0),
      Facet::Math::Quat.identity,
      Facet::Math::Vec3.new(2.0, 2.0, 2.0)
    )
    tbox = box.transform(mat)
    tbox.min.should eq(Facet::Math::Vec3.new(5.0, -1.0, 2.0))
    tbox.max.should eq(Facet::Math::Vec3.new(7.0, 3.0, 8.0))
  end
end
