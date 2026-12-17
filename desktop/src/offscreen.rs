//! A software painter for egui's actual tessellated output.
//!
//! This is useful for visual review when no display server is available. It
//! follows egui_glow's gamma-space texture/color multiplication and premultiplied
//! alpha blending, including bilinear sampling of the font atlas. Native window
//! decorations and GPU paint callbacks are outside this painter's scope.

use eframe::egui::{self, ColorImage, TextureId, epaint};
use std::{collections::HashMap, path::Path};

/// Paint one egui frame to a PNG in physical pixels.
///
/// Keep `textures` between frames: after the first frame egui generally sends
/// patches to its font atlas, rather than complete texture images. Feed every
/// frame's texture delta to this painter, including layout/warm-up frames.
/// Texture sampling clamps to the edge and uses bilinear interpolation, matching
/// the font and image textures used by the desktop. Custom repeat/nearest texture
/// options and GPU callbacks are intentionally not emulated.
pub fn render(
    ctx: &egui::Context,
    output: egui::FullOutput,
    textures: &mut HashMap<TextureId, ColorImage>,
    path: &Path,
    width: u32,
    height: u32,
) -> Result<(), String> {
    let pixels_per_point = output.pixels_per_point;
    if width == 0 || height == 0 || !pixels_per_point.is_finite() || pixels_per_point <= 0.0 {
        return Err("Offscreen dimensions and pixels-per-point must be positive.".into());
    }
    let bytes = (width as usize)
        .checked_mul(height as usize)
        .and_then(|pixels| pixels.checked_mul(4))
        .ok_or("Offscreen image dimensions overflow.")?;
    let mut pixels = Vec::new();
    pixels.try_reserve_exact(bytes).map_err(|e| e.to_string())?;
    pixels.resize(bytes, 0_u8);

    for (id, delta) in output.textures_delta.set {
        apply_texture(textures, id, delta)?;
    }

    let primitives = ctx.tessellate(output.shapes, pixels_per_point);
    let painted: Result<(), String> = (|| {
        for primitive in primitives {
            let clip = Clip::new(primitive.clip_rect, pixels_per_point, width, height);
            if clip.x0 >= clip.x1 || clip.y0 >= clip.y1 {
                continue;
            }
            match primitive.primitive {
                epaint::Primitive::Mesh(mesh) => {
                    let texture = textures.get(&mesh.texture_id).ok_or_else(|| {
                        format!(
                            "Offscreen painter is missing texture {:?}.",
                            mesh.texture_id
                        )
                    })?;
                    if !mesh.is_valid() {
                        return Err("Offscreen painter received an invalid triangle mesh.".into());
                    }
                    paint_mesh(&mut pixels, width, clip, &mesh, texture, pixels_per_point);
                }
                epaint::Primitive::Callback(_) => {
                    return Err("Offscreen painter cannot render a GPU paint callback.".into());
                }
            }
        }
        Ok(())
    })();
    // egui specifies that textures listed in `free` remain valid while painting
    // this frame and must only be removed afterwards.
    for id in output.textures_delta.free {
        textures.remove(&id);
    }
    painted?;

    // PNG stores straight alpha; the compositing buffer above is premultiplied.
    for pixel in pixels.chunks_exact_mut(4) {
        let alpha = pixel[3] as u32;
        if alpha > 0 && alpha < 255 {
            for channel in &mut pixel[..3] {
                *channel = ((*channel as u32 * 255 + alpha / 2) / alpha).min(255) as u8;
            }
        }
    }
    image::save_buffer_with_format(
        path,
        &pixels,
        width,
        height,
        image::ColorType::Rgba8,
        image::ImageFormat::Png,
    )
    .map_err(|e| format!("Could not save offscreen image {}: {e}", path.display()))
}

fn apply_texture(
    textures: &mut HashMap<TextureId, ColorImage>,
    id: TextureId,
    delta: epaint::ImageDelta,
) -> Result<(), String> {
    let epaint::ImageData::Color(image) = delta.image;
    let [width, height] = image.size;
    if width == 0 || height == 0 || width.checked_mul(height) != Some(image.pixels.len()) {
        return Err(format!("Invalid offscreen texture {id:?}."));
    }
    if let Some([x, y]) = delta.pos {
        let target = textures
            .get_mut(&id)
            .ok_or_else(|| format!("Cannot patch missing offscreen texture {id:?}."))?;
        if x.checked_add(width).is_none_or(|end| end > target.size[0])
            || y.checked_add(height).is_none_or(|end| end > target.size[1])
        {
            return Err(format!("Patch exceeds offscreen texture {id:?}."));
        }
        for row in 0..height {
            let start = (y + row) * target.size[0] + x;
            target.pixels[start..start + width]
                .copy_from_slice(&image.pixels[row * width..(row + 1) * width]);
        }
    } else {
        textures.insert(id, (*image).clone());
    }
    Ok(())
}

#[derive(Clone, Copy)]
struct Clip {
    x0: i32,
    y0: i32,
    x1: i32,
    y1: i32,
}

impl Clip {
    fn new(rect: egui::Rect, scale: f32, width: u32, height: u32) -> Self {
        // The same rounding and clamping used by egui_glow's scissor rectangle.
        let x0 = (rect.min.x * scale).round().clamp(0.0, width as f32) as i32;
        let y0 = (rect.min.y * scale).round().clamp(0.0, height as f32) as i32;
        Self {
            x0,
            y0,
            x1: (rect.max.x * scale).round().clamp(x0 as f32, width as f32) as i32,
            y1: (rect.max.y * scale).round().clamp(y0 as f32, height as f32) as i32,
        }
    }
}

#[derive(Clone, Copy)]
struct Vertex {
    x: f64,
    y: f64,
    uv: [f32; 2],
    color: [f32; 4],
}

impl Vertex {
    fn new(vertex: epaint::Vertex, scale: f32) -> Self {
        Self {
            x: (vertex.pos.x * scale) as f64,
            y: (vertex.pos.y * scale) as f64,
            uv: [vertex.uv.x, vertex.uv.y],
            color: vertex.color.to_normalized_gamma_f32(),
        }
    }
}

/// E(x, y) is positive on the inside of a consistently wound triangle.
struct Edge {
    dx: f64,
    dy: f64,
    ax: f64,
    ay: f64,
    inclusive: bool,
}

impl Edge {
    fn new(a: Vertex, b: Vertex) -> Self {
        let dx = b.x - a.x;
        let dy = b.y - a.y;
        Self {
            dx,
            dy,
            ax: a.x,
            ay: a.y,
            inclusive: dy < 0.0 || (dy == 0.0 && dx > 0.0),
        }
    }
    fn at(&self, x: f64, y: f64) -> f64 {
        self.dx * (y - self.ay) - self.dy * (x - self.ax)
    }
    fn contains(&self, value: f64) -> bool {
        value > 0.0 || (value == 0.0 && self.inclusive)
    }
}

fn paint_mesh(
    pixels: &mut [u8],
    width: u32,
    clip: Clip,
    mesh: &epaint::Mesh,
    texture: &ColorImage,
    scale: f32,
) {
    for indices in mesh.indices.chunks_exact(3) {
        let a = Vertex::new(mesh.vertices[indices[0] as usize], scale);
        let mut b = Vertex::new(mesh.vertices[indices[1] as usize], scale);
        let mut c = Vertex::new(mesh.vertices[indices[2] as usize], scale);
        let mut area = Edge::new(a, b).at(c.x, c.y);
        if !area.is_finite() || area.abs() < 1e-10 {
            continue;
        }
        // egui meshes can have either winding. Never cull a back-facing triangle.
        if area < 0.0 {
            std::mem::swap(&mut b, &mut c);
            area = -area;
        }
        let x0 = ((a.x.min(b.x).min(c.x) - 0.5).ceil() as i32).max(clip.x0);
        let y0 = ((a.y.min(b.y).min(c.y) - 0.5).ceil() as i32).max(clip.y0);
        let x1 = ((a.x.max(b.x).max(c.x) - 0.5).floor() as i32 + 1).min(clip.x1);
        let y1 = ((a.y.max(b.y).max(c.y) - 0.5).floor() as i32 + 1).min(clip.y1);
        if x0 >= x1 || y0 >= y1 {
            continue;
        }

        let edges = [Edge::new(b, c), Edge::new(c, a), Edge::new(a, b)];
        let inverse_area = 1.0 / area;
        let fixed_color =
            if a.uv == b.uv && a.uv == c.uv && a.color == b.color && a.color == c.color {
                let sampled = sample(texture, a.uv);
                Some(std::array::from_fn::<_, 4, _>(|i| sampled[i] * a.color[i]))
            } else {
                None
            };

        for y in y0..y1 {
            let py = y as f64 + 0.5;
            let px = x0 as f64 + 0.5;
            let mut bary = [
                edges[0].at(px, py),
                edges[1].at(px, py),
                edges[2].at(px, py),
            ];
            let mut offset = (y as usize * width as usize + x0 as usize) * 4;
            for _x in x0..x1 {
                // Top-left fill prevents the two triangles of a translucent
                // rectangle from blending their shared diagonal twice.
                if edges[0].contains(bary[0])
                    && edges[1].contains(bary[1])
                    && edges[2].contains(bary[2])
                {
                    let source = match fixed_color {
                        Some(source) => source,
                        None => {
                            let wa = (bary[0] * inverse_area) as f32;
                            let wb = (bary[1] * inverse_area) as f32;
                            let wc = (bary[2] * inverse_area) as f32;
                            let uv = [
                                a.uv[0] * wa + b.uv[0] * wb + c.uv[0] * wc,
                                a.uv[1] * wa + b.uv[1] * wb + c.uv[1] * wc,
                            ];
                            let texel = sample(texture, uv);
                            std::array::from_fn(|i| {
                                texel[i] * (a.color[i] * wa + b.color[i] * wb + c.color[i] * wc)
                            })
                        }
                    };
                    blend(&mut pixels[offset..offset + 4], source);
                }
                bary[0] -= edges[0].dy;
                bary[1] -= edges[1].dy;
                bary[2] -= edges[2].dy;
                offset += 4;
            }
        }
    }
}

/// Normalized UVs address pixel centers at (pixel + 0.5) / texture_size.
fn sample(texture: &ColorImage, uv: [f32; 2]) -> [f32; 4] {
    let [width, height] = texture.size;
    let x = (uv[0] * width as f32 - 0.5).clamp(0.0, (width - 1) as f32);
    let y = (uv[1] * height as f32 - 0.5).clamp(0.0, (height - 1) as f32);
    let x0 = x.floor() as usize;
    let y0 = y.floor() as usize;
    let x1 = (x0 + 1).min(width - 1);
    let y1 = (y0 + 1).min(height - 1);
    let fx = x - x0 as f32;
    let fy = y - y0 as f32;
    let p00 = texture.pixels[y0 * width + x0].to_array();
    let p10 = texture.pixels[y0 * width + x1].to_array();
    let p01 = texture.pixels[y1 * width + x0].to_array();
    let p11 = texture.pixels[y1 * width + x1].to_array();
    std::array::from_fn(|i| {
        let top = p00[i] as f32 + (p10[i] as f32 - p00[i] as f32) * fx;
        let bottom = p01[i] as f32 + (p11[i] as f32 - p01[i] as f32) * fx;
        top + (bottom - top) * fy
    })
}

fn blend(destination: &mut [u8], source: [f32; 4]) {
    let inverse_alpha = 1.0 - source[3] / 255.0;
    for i in 0..4 {
        destination[i] = (source[i] + destination[i] as f32 * inverse_alpha)
            .round()
            .clamp(0.0, 255.0) as u8;
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use egui::{Color32, pos2};

    fn quad(color: Color32) -> epaint::Mesh {
        epaint::Mesh {
            indices: vec![0, 1, 2, 2, 3, 0],
            vertices: [[0.0, 0.0], [8.0, 0.0], [8.0, 8.0], [0.0, 8.0]]
                .into_iter()
                .map(|[x, y]| epaint::Vertex {
                    pos: pos2(x, y),
                    uv: pos2(0.5, 0.5),
                    color,
                })
                .collect(),
            texture_id: TextureId::Managed(0),
        }
    }

    #[test]
    fn shared_edges_blend_once_with_either_winding_and_clip() {
        let texture = ColorImage::filled([1, 1], Color32::WHITE);
        let mut mesh = quad(Color32::from_rgba_premultiplied(128, 0, 0, 128));
        // Intentionally reverse one triangle; egui makes no winding guarantee.
        mesh.indices[3..].reverse();
        let clip = Clip {
            x0: 2,
            y0: 1,
            x1: 6,
            y1: 7,
        };
        let mut pixels = vec![255; 8 * 8 * 4];
        paint_mesh(&mut pixels, 8, clip, &mesh, &texture, 1.0);
        for y in 0..8 {
            for x in 0..8 {
                let expected = if (2..6).contains(&x) && (1..7).contains(&y) {
                    [255, 127, 127, 255]
                } else {
                    [255; 4]
                };
                assert_eq!(
                    &pixels[(y * 8 + x) * 4..(y * 8 + x + 1) * 4],
                    &expected,
                    "pixel ({x}, {y})"
                );
            }
        }
    }

    #[test]
    fn texture_patches_preserve_surroundings_and_sample_between_texels() {
        let mut textures = HashMap::new();
        let id = TextureId::Managed(0);
        apply_texture(
            &mut textures,
            id,
            epaint::ImageDelta::full(
                ColorImage::filled([2, 2], Color32::BLACK),
                egui::TextureOptions::LINEAR,
            ),
        )
        .unwrap();
        apply_texture(
            &mut textures,
            id,
            epaint::ImageDelta::partial(
                [1, 0],
                ColorImage::filled([1, 2], Color32::WHITE),
                egui::TextureOptions::LINEAR,
            ),
        )
        .unwrap();
        assert_eq!(
            textures[&id].pixels,
            [
                Color32::BLACK,
                Color32::WHITE,
                Color32::BLACK,
                Color32::WHITE
            ]
        );
        assert_eq!(
            sample(&textures[&id], [0.5, 0.5]),
            [127.5, 127.5, 127.5, 255.0]
        );
        assert_eq!(sample(&textures[&id], [-1.0, -1.0]), [0.0, 0.0, 0.0, 255.0]);
        assert!(
            apply_texture(
                &mut textures,
                id,
                epaint::ImageDelta::partial(
                    [2, 0],
                    ColorImage::filled([1, 1], Color32::RED),
                    egui::TextureOptions::LINEAR,
                )
            )
            .is_err()
        );
    }

    #[test]
    fn full_output_writes_straight_alpha_png_before_freeing_textures() {
        let ctx = egui::Context::default();
        let mut output = ctx.run(egui::RawInput::default(), |_| {});
        let id = TextureId::User(42);
        let mut mesh = quad(Color32::from_rgba_premultiplied(128, 0, 0, 128));
        mesh.texture_id = id;
        output.shapes.push(epaint::ClippedShape {
            clip_rect: egui::Rect::from_min_max(pos2(0.0, 0.0), pos2(8.0, 8.0)),
            shape: epaint::Shape::mesh(mesh),
        });
        output.textures_delta.set.push((
            id,
            epaint::ImageDelta::full(
                ColorImage::filled([1, 1], Color32::WHITE),
                egui::TextureOptions::LINEAR,
            ),
        ));
        output.textures_delta.free.push(id);
        let path =
            std::env::temp_dir().join(format!("qingfeng-offscreen-test-{}.png", std::process::id()));
        let mut textures = HashMap::new();
        render(&ctx, output, &mut textures, &path, 8, 8).unwrap();
        let image = image::open(&path).unwrap().into_rgba8();
        std::fs::remove_file(path).unwrap();
        assert_eq!(image.get_pixel(4, 4).0, [255, 0, 0, 128]);
        assert!(!textures.contains_key(&id));
    }
}
