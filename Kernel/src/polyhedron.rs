// SPDX-License-Identifier: Apache-2.0

//! A solid with flat faces, from its corners and the corners round each face: a tetrahedron, an
//! octahedron, a dodecahedron, an icosahedron, whose corners whoever asks works out.

use springrep::{
    ctx,
    math::{Frame, Point3, Vec3},
    sew::{self, Piece, Span},
    topo::Brep,
};

use crate::{Outcome, cx, kernel};

/// The solid on `frame` whose corners are `points`, in the frame's coordinates, and whose faces
/// are `faces`: each the corners round it in order, by their place in `points`, three or more
/// and all in one plane. Its faces are `f1`, `f2` and so on, in the order given.
pub fn polyhedron(frame: &Frame, points: &[[f64; 3]], faces: &[Vec<usize>], name: &str) -> Outcome<Brep> {
    if points.len() < 4 || faces.len() < 4 {
        return Err("a solid with flat faces has four corners and four faces or more".into());
    }
    let at: Vec<Point3> = points.iter().map(|p| frame.to_world(Vec3::new(p[0], p[1], p[2]))).collect();
    let mut pieces = Vec::new();
    for (number, face) in faces.iter().enumerate() {
        if face.len() < 3 {
            return Err(format!("face {} has fewer than three corners", number + 1).into());
        }
        let mut ring = Vec::with_capacity(face.len());
        for &corner in face {
            let Some(&p) = at.get(corner) else {
                return Err(format!("face {} names a corner there is not", number + 1).into());
            };
            ring.push(p);
        }
        for i in 0..ring.len() {
            if ring[i].dist(ring[(i + 1) % ring.len()]) <= 1e-9 {
                return Err(format!("face {} has two corners in one place", number + 1).into());
            }
        }
        let spans = (0..ring.len())
            .map(|i| kernel(Span::line(ring[i], ring[(i + 1) % ring.len()])))
            .collect::<Outcome<Vec<_>>>()?;
        pieces.push(kernel(Piece::planar(vec![spans], &format!("f{}", number + 1)))?);
    }
    kernel(sew::sew(&pieces, 0.0, name))
}

/// The solid whose faces are flat, read from a file of triangles: `points` are its corners,
/// already in place, and each of `faces` is the loops round one face by their place in
/// `points`, its outline first and then any holes in it. A face is a triangle of the file or
/// triangles of it that lie in one plane and were taken together (see `MeshImport.swift`).
/// Its faces are `f1`, `f2` and so on, in the order given; the corners are each one point,
/// so the pieces are sewn where they share them and nowhere else.
pub fn faceted(points: &[[f64; 3]], faces: &[Vec<Vec<usize>>], name: &str) -> Outcome<Brep> {
    if points.len() < 4 || faces.len() < 4 {
        return Err("a solid with flat faces has four corners and four faces or more".into());
    }
    let at: Vec<Point3> = points.iter().map(|p| Point3::new(p[0], p[1], p[2])).collect();
    let mut pieces = Vec::with_capacity(faces.len());
    for (number, face) in faces.iter().enumerate() {
        let mut loops = Vec::with_capacity(face.len());
        for corners in face {
            if corners.len() < 3 {
                return Err(format!("face {} has a loop of fewer than three corners", number + 1).into());
            }
            let mut spans = Vec::with_capacity(corners.len());
            for i in 0..corners.len() {
                let (Some(&a), Some(&b)) = (at.get(corners[i]), at.get(corners[(i + 1) % corners.len()])) else {
                    return Err(format!("face {} names a corner there is not", number + 1).into());
                };
                if a.dist(b) <= 1e-9 {
                    return Err(format!("face {} has two corners in one place", number + 1).into());
                }
                spans.push(kernel(Span::line(a, b))?);
            }
            loops.push(spans);
        }
        if loops.is_empty() {
            return Err(format!("face {} has no outline", number + 1).into());
        }
        pieces.push(kernel(Piece::planar(loops, &format!("f{}", number + 1)))?);
    }
    // Faces that share no corner, directly or through others, bound solids of their own: each is
    // sewn alone, which keeps sewing (that matches every corner with every other) quick for a
    // file of many parts, and the solids are joined, as parts a file sets into each other are.
    let mut root: Vec<usize> = (0..points.len()).collect();
    fn find(root: &mut [usize], mut i: usize) -> usize {
        while root[i] != i {
            root[i] = root[root[i]];
            i = root[i];
        }
        i
    }
    for face in faces {
        let first = face[0][0];
        for &corner in face.iter().flatten() {
            let (a, b) = (find(&mut root, first), find(&mut root, corner));
            if a != b {
                root[b] = a;
            }
        }
    }
    let mut shell_of: std::collections::HashMap<usize, usize> = std::collections::HashMap::new();
    let mut shells: Vec<Vec<Piece>> = Vec::new();
    for (face, piece) in faces.iter().zip(pieces) {
        let key = find(&mut root, face[0][0]);
        let next = shells.len();
        let at = *shell_of.entry(key).or_insert(next);
        if at == next {
            shells.push(Vec::new());
        }
        shells[at].push(piece);
    }
    let solids = shells
        .iter()
        .map(|pieces| kernel(ctx::sew::sew(&cx(), pieces, 0.0, name)))
        .collect::<Outcome<Vec<Brep>>>()?;
    match solids.len() {
        1 => Ok(solids.into_iter().next().unwrap()),
        _ => kernel(ctx::boolean::union_all(&cx(), &solids.iter().collect::<Vec<_>>())),
    }
}
