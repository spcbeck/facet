use std::borrow::Cow;
use std::env;
use std::fs::{self, File};
use std::io::BufWriter;
use std::path::Path;
use std::process;

use gltf::json::validation::Checked;
use gltf::mesh::Mode;

fn usage() -> ! {
    eprintln!("Usage:");
    eprintln!("  rust_gltf_bench inspect <path>");
    eprintln!("  rust_gltf_bench validate <path>");
    eprintln!("  rust_gltf_bench simplify <in.glb> <out.glb> <ratio> <error>");
    process::exit(2);
}

fn cmd_inspect(path: &str) -> Result<(), String> {
    let gltf = gltf::Gltf::open(path).map_err(|e| format!("open error: {e}"))?;
    let base = Path::new(path).parent();
    let buffers = gltf::import_buffers(&gltf.document, base, gltf.blob)
        .map_err(|e| format!("buffer import error: {e}"))?;
    let doc = &gltf.document;

    let mut total_tris: usize = 0;
    let mut total_verts: usize = 0;
    let mut total_prims: usize = 0;
    let mut bmin = [f32::INFINITY; 3];
    let mut bmax = [f32::NEG_INFINITY; 3];
    let mut has_bounds = false;

    for mesh in doc.meshes() {
        for prim in mesh.primitives() {
            total_prims += 1;
            let reader = prim.reader(|b| Some(&buffers[b.index()]));
            let vcount = prim
                .get(&gltf::Semantic::Positions)
                .map(|a| a.count())
                .unwrap_or(0);
            total_verts += vcount;

            if let Some(positions) = reader.read_positions() {
                for p in positions {
                    has_bounds = true;
                    for i in 0..3 {
                        if p[i] < bmin[i] {
                            bmin[i] = p[i];
                        }
                        if p[i] > bmax[i] {
                            bmax[i] = p[i];
                        }
                    }
                }
            }

            if prim.mode() == Mode::Triangles {
                let icount = if let Some(indices) = reader.read_indices() {
                    indices.into_u32().count()
                } else {
                    vcount
                };
                total_tris += icount / 3;
            }
        }
    }

    println!(
        "scenes={} nodes={} meshes={} prims={} tris={} verts={} materials={} textures={} images={} anims={} skins={}",
        doc.scenes().len(),
        doc.nodes().len(),
        doc.meshes().len(),
        total_prims,
        total_tris,
        total_verts,
        doc.materials().len(),
        doc.textures().len(),
        doc.images().len(),
        doc.animations().len(),
        doc.skins().len()
    );
    if has_bounds {
        println!(
            "bounds=[{:.4}, {:.4}, {:.4}]..[{:.4}, {:.4}, {:.4}]",
            bmin[0], bmin[1], bmin[2], bmax[0], bmax[1], bmax[2]
        );
    }
    Ok(())
}

fn cmd_validate(path: &str) -> Result<(), String> {
    let gltf = gltf::Gltf::open(path).map_err(|e| format!("open error: {e}"))?;
    let base = Path::new(path).parent();
    let buffers = gltf::import_buffers(&gltf.document, base, gltf.blob)
        .map_err(|e| format!("buffer import error: {e}"))?;
    let doc = &gltf.document;

    for mesh in doc.meshes() {
        for (p_idx, prim) in mesh.primitives().enumerate() {
            let reader = prim.reader(|b| Some(&buffers[b.index()]));
            let positions = reader.read_positions().ok_or_else(|| {
                format!("mesh {} prim {}: missing POSITION", mesh.index(), p_idx)
            })?;
            let mut pos_count: usize = 0;
            for p in positions {
                if !p[0].is_finite() || !p[1].is_finite() || !p[2].is_finite() {
                    return Err(format!(
                        "mesh {} prim {}: non-finite position at vertex {}",
                        mesh.index(),
                        p_idx,
                        pos_count
                    ));
                }
                pos_count += 1;
            }
            if let Some(indices) = reader.read_indices() {
                for (i_idx, idx) in indices.into_u32().enumerate() {
                    if (idx as usize) >= pos_count {
                        return Err(format!(
                            "mesh {} prim {}: index {} ({}) out of bounds (verts={})",
                            mesh.index(),
                            p_idx,
                            i_idx,
                            idx,
                            pos_count
                        ));
                    }
                }
            }
        }
    }

    println!(
        "valid: meshes={} nodes={} buffers={}",
        doc.meshes().len(),
        doc.nodes().len(),
        buffers.len()
    );
    Ok(())
}

fn cmd_simplify(in_path: &str, out_path: &str, ratio: f32, target_error: f32) -> Result<(), String> {
    let raw = fs::read(in_path).map_err(|e| format!("read error: {e}"))?;
    let glb = gltf::Glb::from_slice(&raw).map_err(|e| format!("glb parse error: {e}"))?;
    let mut root: gltf::json::Root =
        serde_json::from_slice(&glb.json).map_err(|e| format!("json parse error: {e}"))?;
    let mut bin_data: Vec<u8> = glb
        .bin
        .as_ref()
        .map(|b| b.to_vec())
        .unwrap_or_default();

    // Also parse via gltf::Document for convenient accessor reading over the single GLB buffer.
    let doc = gltf::Document::from_json(root.clone())
        .map_err(|e| format!("document validation error: {e}"))?;
    let buffers = [gltf::buffer::Data(bin_data.clone())];

    let mut mesh_updates: Vec<(usize, usize, Vec<u32>)> = Vec::new();

    for mesh in doc.meshes() {
        for (p_idx, prim) in mesh.primitives().enumerate() {
            if prim.mode() != Mode::Triangles {
                continue;
            }
            let reader = prim.reader(|b| buffers.get(b.index()).map(|d| d.0.as_slice()));
            let positions: Vec<[f32; 3]> = match reader.read_positions() {
                Some(iter) => iter.collect(),
                None => continue,
            };
            if positions.is_empty() {
                continue;
            }
            let indices: Vec<u32> = match reader.read_indices() {
                Some(iter) => iter.into_u32().collect(),
                None => (0..positions.len() as u32).collect(),
            };
            if indices.len() < 3 {
                continue;
            }

            let pos_bytes: &[u8] = unsafe {
                std::slice::from_raw_parts(
                    positions.as_ptr() as *const u8,
                    positions.len() * std::mem::size_of::<[f32; 3]>(),
                )
            };
            let vertex_adapter = meshopt::VertexDataAdapter::new(pos_bytes, 12, 0)
                .map_err(|e| format!("VertexDataAdapter error: {e:?}"))?;

            let target_count = (((indices.len() as f32) * ratio).round() as usize / 3) * 3;
            let target_count = target_count.max(3).min(indices.len());

            let mut simplified = meshopt::simplify(
                &indices,
                &vertex_adapter,
                target_count,
                target_error,
                meshopt::SimplifyOptions::None,
                None,
            );
            if simplified.is_empty() {
                simplified = indices;
            }
            meshopt::optimize_vertex_cache_in_place(&mut simplified, positions.len());
            mesh_updates.push((mesh.index(), p_idx, simplified));
        }
    }

    for (mesh_idx, prim_idx, new_indices) in mesh_updates {
        while bin_data.len() % 4 != 0 {
            bin_data.push(0);
        }
        let byte_offset = bin_data.len();
        let byte_length = new_indices.len() * 4;
        for idx in &new_indices {
            bin_data.extend_from_slice(&idx.to_le_bytes());
        }

        let min_idx = *new_indices.iter().min().unwrap_or(&0);
        let max_idx = *new_indices.iter().max().unwrap_or(&0);

        let bv_index = root.buffer_views.len();
        root.buffer_views.push(gltf::json::buffer::View {
            buffer: gltf::json::Index::new(0),
            byte_length: gltf::json::validation::USize64(byte_length as u64),
            byte_offset: Some(gltf::json::validation::USize64(byte_offset as u64)),
            byte_stride: None,
            extensions: Default::default(),
            extras: Default::default(),
            name: None,
            target: Some(Checked::Valid(gltf::json::buffer::Target::ElementArrayBuffer)),
        });

        let acc_index = root.accessors.len();
        root.accessors.push(gltf::json::Accessor {
            buffer_view: Some(gltf::json::Index::new(bv_index as u32)),
            byte_offset: Some(gltf::json::validation::USize64(0)),
            count: gltf::json::validation::USize64(new_indices.len() as u64),
            component_type: Checked::Valid(gltf::json::accessor::GenericComponentType(
                gltf::json::accessor::ComponentType::U32,
            )),
            extensions: Default::default(),
            extras: Default::default(),
            type_: Checked::Valid(gltf::json::accessor::Type::Scalar),
            min: Some(serde_json::json!([min_idx])),
            max: Some(serde_json::json!([max_idx])),
            name: None,
            normalized: false,
            sparse: None,
        });

        root.meshes[mesh_idx].primitives[prim_idx].indices =
            Some(gltf::json::Index::new(acc_index as u32));
    }

    if !root.buffers.is_empty() {
        root.buffers[0].byte_length = gltf::json::validation::USize64(bin_data.len() as u64);
    }

    let json_bytes = serde_json::to_vec(&root).map_err(|e| format!("json serialize error: {e}"))?;
    let out_glb = gltf::Glb {
        header: gltf::binary::Header {
            magic: *b"glTF",
            version: 2,
            length: 0, // computed by to_writer
        },
        json: Cow::Owned(json_bytes),
        bin: if bin_data.is_empty() {
            None
        } else {
            Some(Cow::Owned(bin_data))
        },
    };

    if let Some(parent) = Path::new(out_path).parent() {
        if !parent.as_os_str().is_empty() {
            fs::create_dir_all(parent).map_err(|e| format!("mkdir error: {e}"))?;
        }
    }
    let file = File::create(out_path).map_err(|e| format!("create output error: {e}"))?;
    let writer = BufWriter::new(file);
    out_glb
        .to_writer(writer)
        .map_err(|e| format!("glb write error: {e}"))?;
    Ok(())
}

fn main() {
    let args: Vec<String> = env::args().collect();
    if args.len() < 3 {
        usage();
    }
    let res = match args[1].as_str() {
        "inspect" => cmd_inspect(&args[2]),
        "validate" => cmd_validate(&args[2]),
        "simplify" => {
            if args.len() < 6 {
                usage();
            }
            let ratio: f32 = args[4].parse().unwrap_or_else(|_| usage());
            let error: f32 = args[5].parse().unwrap_or_else(|_| usage());
            cmd_simplify(&args[2], &args[3], ratio, error)
        }
        _ => usage(),
    };
    if let Err(err) = res {
        eprintln!("error: {err}");
        process::exit(1);
    }
}
