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

  it "computes Schema::Node#local_matrix from explicit matrix and from TRS" do
    explicit = Array(Float64).new(16, 0.0)
    explicit[0] = 2.0; explicit[5] = 3.0; explicit[10] = 4.0; explicit[15] = 1.0
    explicit[12] = 7.0; explicit[13] = 8.0; explicit[14] = 9.0
    node_mat = Facet::Schema::Node.new(matrix: explicit)
    p1 = node_mat.local_matrix.transform_point(Facet::Math::Vec3.new(1.0, 1.0, 1.0))
    p1.x.should be_close(9.0, 1e-9)
    p1.y.should be_close(11.0, 1e-9)
    p1.z.should be_close(13.0, 1e-9)

    node_trs = Facet::Schema::Node.new(translation: [1.0, 2.0, 3.0], scale: [2.0, 2.0, 2.0])
    p2 = node_trs.local_matrix.transform_point(Facet::Math::Vec3.new(1.0, 1.0, 1.0))
    p2.x.should be_close(3.0, 1e-9)
    p2.y.should be_close(4.0, 1e-9)
    p2.z.should be_close(5.0, 1e-9)
  end
end
