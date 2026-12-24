// SPDX-License-Identifier: Apache-2.0

//! The names of an import's faces.
//!
//! The kernel names the faces of a STEP file it did not write `face_<i>`, counting them in
//! the order the file holds them, so the same part written again with its faces in another
//! order has every name on another face. Here each such face is named `face_<hash>` after
//! what it is and where it is instead, which the order of the file has no say in.
//!
//! What goes into the hash is the kind of surface with the sizes that belong to the kind (a
//! cylinder's radius, a cone's half angle), the face's area, the box around it, its centroid,
//! and for a flat face the way it looks out of the solid. None of these depends on how the
//! file parametrizes the surface or where it starts a loop. Lengths are taken to the nearest
//! micron and areas to the nearest thousandth of a square millimeter, so the last digits a
//! writer prints differently do not change a name; a number that is round in the file sits in
//! the middle of its step, not at an edge.
//!
//! Faces that hash alike are the same surface over the same region, facing the same way
//! where that can be told: the faces two solids of the file touch along, or a solid the file
//! holds twice in one place. The first keeps the bare name and the others are `face_<hash>_2`,
//! `_3` and so on, in the order of the solids they belong to (by each solid's box and
//! volume), and in the file's order only between faces that tie on that too.
//!
//! A file this kernel wrote carries the names its faces had when written (`Pad.e1`). Those are
//! names of another document's features, so they are kept under the import's own:
//! `<import>.Pad.e1`. Nothing a document names itself can then be mistaken for them, and
//! nothing of a foreign file's can either.

use std::collections::{BTreeMap, BTreeSet};

use springrep::{
    geom::Surface,
    measure,
    topo::{Brep, FaceId, FaceName},
};

/// Whether `face` is a number the kernel counted out, and not a name anything gave.
fn counted(face: &str) -> bool {
    face.strip_prefix("face_").is_some_and(|n| !n.is_empty() && n.len() < HASH_DIGITS && n.bytes().all(|b| b.is_ascii_digit()))
}

/// A hash is written with this many digits, more than a count of faces ever has, so that
/// no hash reads as a count.
const HASH_DIGITS: usize = 12;

struct Hash(u64);

impl Hash {
    fn new() -> Hash {
        Hash(0xcbf2_9ce4_8422_2325)
    }

    /// FNV-1a, written out here because the names it makes are kept in documents: a hash of
    /// the standard library's may change with the compiler.
    fn add(&mut self, value: i64) {
        for byte in value.to_le_bytes() {
            self.0 = (self.0 ^ u64::from(byte)).wrapping_mul(0x0000_0100_0000_01b3);
        }
    }

    /// `value` to the nearest `step`.
    fn near(&mut self, value: f64, step: f64) {
        // Saturating, and zero for what is not a number: a face is named whatever it is.
        self.add((value / step).round() as i64);
    }

    fn digits(&self) -> String {
        // Mixed once more, since the digits kept are not all of it.
        let mut x = self.0;
        x = (x ^ (x >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
        x = (x ^ (x >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
        x ^= x >> 31;
        format!("{:0width$x}", x >> (64 - 4 * HASH_DIGITS), width = HASH_DIGITS)
    }
}

const LENGTH: f64 = 1e-3;
const AREA: f64 = 1e-3;
const ANGLE: f64 = 1e-6;
const DIRECTION: f64 = 1e-4;

fn fingerprint(b: &Brep, id: FaceId) -> String {
    let face = b.face(id);
    let mut hash = Hash::new();
    match &face.surface {
        Surface::Plane(plane) => {
            hash.add(1);
            let out = if face.reversed { -plane.frame.z } else { plane.frame.z };
            for part in out.to_array() {
                hash.near(part, DIRECTION);
            }
        }
        Surface::Cylinder(s) => {
            hash.add(2);
            hash.near(s.radius, LENGTH);
        }
        Surface::Cone(s) => {
            hash.add(3);
            hash.near(s.half_angle.abs(), ANGLE);
        }
        Surface::Sphere(s) => {
            hash.add(4);
            hash.near(s.radius, LENGTH);
        }
        Surface::Torus(s) => {
            hash.add(5);
            hash.near(s.major, LENGTH);
            hash.near(s.minor, LENGTH);
        }
        Surface::Extrusion(_) => hash.add(6),
        Surface::Revolution(_) => hash.add(7),
        Surface::Ruled(_) => hash.add(8),
        Surface::Nurbs(_) => hash.add(9),
    }
    hash.near(measure::face_area(b, id), AREA);
    let bounds = measure::face_bbox(b, id);
    for part in bounds.min.to_array().into_iter().chain(bounds.max.to_array()) {
        hash.near(part, LENGTH);
    }
    for part in measure::face_centroid(b, id).to_array() {
        hash.near(part, LENGTH);
    }
    hash.digits()
}

/// What tells apart the solids two faces alike in themselves belong to.
fn solid_key(b: &Brep, id: FaceId) -> Vec<i64> {
    let Some(solid) = b.face(id).shell.and_then(|shell| b.shell(shell).solid) else { return Vec::new() };
    let bounds = measure::solid_bbox(b, solid);
    let near = |value: f64, step: f64| (value / step).round() as i64;
    let mut key: Vec<i64> =
        bounds.min.to_array().into_iter().chain(bounds.max.to_array()).map(|part| near(part, LENGTH)).collect();
    key.push(near(measure::solid_volume(b, solid), LENGTH));
    key
}

/// Names the faces of `brep`, as the kernel read it from a STEP file for the feature
/// `feature`, as the top of this file says. Gives each name the kernel had given with the
/// name that takes its place, in the order of the file's faces: what a document written
/// when faces were counted is brought up to date by.
pub fn name_import(brep: &mut Brep, feature: &str) -> Vec<(String, String)> {
    let mut hashed: BTreeMap<String, Vec<(FaceId, FaceName)>> = BTreeMap::new();
    let mut order = Vec::new();
    let mut kept = BTreeSet::new();
    for id in brep.face_ids().filter(|&id| brep.face(id).shell.is_some()) {
        let names = &brep.face(id).names;
        let one = names.first().filter(|name| names.len() == 1 && name.feature == feature && counted(&name.face));
        match one {
            Some(name) => {
                hashed.entry(fingerprint(brep, id)).or_default().push((id, name.clone()));
                order.push(name.clone());
            }
            None => {
                for name in names {
                    if kept.insert(name.clone()) {
                        order.push(name.clone());
                    }
                }
            }
        }
    }
    let mut new: BTreeMap<FaceName, FaceName> =
        kept.into_iter().map(|name| (name.clone(), FaceName::new(feature, name.to_string()))).collect();
    for (hash, mut faces) in hashed {
        if faces.len() > 1 {
            // Stable: faces of solids that tie stay in the file's order.
            faces.sort_by_cached_key(|(id, _)| solid_key(brep, *id));
        }
        for (index, (_, old)) in faces.into_iter().enumerate() {
            let face = if index == 0 { format!("face_{hash}") } else { format!("face_{hash}_{}", index + 1) };
            new.insert(old, FaceName::new(feature, face));
        }
    }
    brep.rename_faces(|name| new.get(name).cloned().or_else(|| Some(name.clone())));
    order.into_iter().map(|old| (old.to_string(), new[&old].to_string())).collect()
}
