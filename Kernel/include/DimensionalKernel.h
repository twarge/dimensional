// SPDX-License-Identifier: Apache-2.0
// The C ABI of Kernel/src/lib.rs: springrep, reached from Swift.
//
// Solids are immutable once made, so one may be read from any thread and
// handed to any number of operations. Every `char *` returned is owned by the
// caller and released with dm_string_free; every error is a message in *error,
// released the same way, with the function's result null.

#ifndef DIMENSIONAL_KERNEL_H
#define DIMENSIONAL_KERNEL_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct DMSolid DMSolid;
typedef struct DMAssemblyDrag DMAssemblyDrag;
typedef struct DMMesh DMMesh;

/// The springrep release and source digest this build links.
char *dm_kernel_version(void);

void dm_string_free(char *string);

/// Something to stop a build by: handed to each `dm_op` of the build, and told
/// to stop from any thread. A boolean, a blend, a sweep and an edit of faces
/// look for it as they go and fail with the message "canceled" where they find
/// it; anything else finishes what it is at. Freed after the last operation
/// handed it has returned.
typedef struct DMStop DMStop;
DMStop *dm_stop_new(void);
void dm_stop_now(const DMStop *stop);
void dm_stop_free(DMStop *stop);

/// Runs one operation, described by `json` (see `Op` in lib.rs), on `inputs`.
/// `stop` is null, or what stops it partway.
DMSolid *dm_op(const char *json, const DMSolid *const *inputs, size_t input_count, const DMStop *stop,
               char **error);
void dm_solid_free(DMSolid *solid);

/// What of a solid is quick to say, as JSON: its bounding box (`min`, `max`),
/// how many `solids` and `faces` it has, and an import's `notes` and `color`.
char *dm_solid_info(const DMSolid *solid, char **error);

/// What of a solid takes integrating over every face, as JSON: `volume`,
/// `area`, `center`, and `inertia` about the center at unit density.
char *dm_solid_mass(const DMSolid *solid, char **error);

/// What one or two picks of `solids` are (faces, edges and corners by their
/// kernel numbers, or whole solids, each standing where a rigid transform puts
/// it), and the least distance between two, as JSON: see measuring.rs.
char *dm_measure(const DMSolid *const *solids, size_t count, const char *json, char **error);

/// The plane of the flat face named `face` (`feature.face`), as JSON:
/// `{"origin": [x, y, z], "normal": [x, y, z]}`, the normal out of the solid.
/// Null, with a message, when there is no such face or it is not flat.
char *dm_solid_face_plane(const DMSolid *solid, const char *face, char **error);

/// The same of the faces `json` numbers, as dm_solid_topology numbers them:
/// `{"faces": [n, …], "name": what to call them in a message}`.
char *dm_solid_faces_plane(const DMSolid *solid, const char *json, char **error);

/// The faces, which of them meet and the corners they meet at, without
/// drawing the solid, as JSON: `{"faces": [{"id": n, "names": […], "at": [x,
/// y, z]}, …], "edges": [{"faces": [i, j]}, …], "vertices": [{"at": [x, y,
/// z], "faces": [i, j, k]}, …]}`. `id` is the number an operation takes a
/// face by; an edge's and a corner's faces are places in the list, from 1.
char *dm_solid_topology(const DMSolid *solid, char **error);

/// The bends of a bent sheet laid flat from a face, as an unfold lays it:
/// takes `{"face": id or "feature.face", "k": k-factor}` and gives
/// `{"origin", "x", "y", "z", "thickness", "bends": [{"feature", "near":
/// [[x, y], [x, y]], "far": [[x, y], [x, y]], "angle", "radius", "up"}, …]}`,
/// each bend's tangent lines in the plane of the frame `origin`, `x`, `y`,
/// whose `z` looks out of the kept face (see Kernel/src/sheet.rs).
char *dm_solid_flat_bends(const DMSolid *solid, const char *json, char **error);

/// Every named flat face, as JSON: `[{"names": […], "origin": […], "normal":
/// […]}, …]`, each normal out of the solid.
char *dm_solid_flat_faces(const DMSolid *solid, char **error);

/// The holes in a solid, found from its faces alone, as JSON: `[{"origin",
/// "dir", "section": [[r, depth], …], "end", "flatMouth", "whole", "faces",
/// "names"}, …]` (see Kernel/src/holes.rs).
char *dm_solid_holes(const DMSolid *solid, char **error);

/// What of a solid another can be lined up with, as JSON: `{"faces": [{"is":
/// "plane" | "cylinder" | "cone" | "sphere" | "torus" | "other", "at", "way",
/// "radius", "inner"}, …], "edges": [{"is": "line" | "circle" | "other",
/// "from", "to", "at", "way", "radius", "full"}, …], "corners": [[x, y, z],
/// …]}`, each list in the order `dm_solid_topology` has it (see
/// Kernel/src/landmarks.rs).
char *dm_solid_landmarks(const DMSolid *solid, char **error);

/// Begins a drag of mated things. Takes `{"things": [[x, y, z, qx, qy, qz,
/// qw], …], "held": [...], "grip": n, "at": [x, y, z], "size": s}`: where each
/// thing stands, the first being what the rest are in; what holds one to
/// another (see `Held` in Kernel/src/assembly.rs); and which is taken hold of,
/// at which point of it. Null, with a message, where that cannot be dragged.
DMAssemblyDrag *dm_assembly_drag_begin(const char *json, char **error);
/// The pointer's line of sight is now through the first three of `ray` along
/// the last three. Tells `poses` where every thing then stands, seven numbers
/// each for `count` things, and `short` how far the thing in hand is from
/// where it was asked to be. 1 where it is there, 0 where it is as near as
/// what holds it lets it come, -1 where the solver came to no answer.
int32_t dm_assembly_drag_pull(DMAssemblyDrag *drag, const double *ray, double *poses, size_t count, double *short_by);
/// The same, with the thing in hand to stand at `pose`, seven numbers.
int32_t dm_assembly_drag_bring(DMAssemblyDrag *drag, const double *pose, double *poses, size_t count, double *short_by);
void dm_assembly_drag_free(DMAssemblyDrag *drag);

/// Where one thing has to stand to meet what is asked of it, those asked
/// first going before those after (see Kernel/src/placement.rs). Takes `count`
/// `conditions`, eleven numbers each: which it is (0 a direction along another,
/// 1 a point in a plane, 2 on a line, 3 at a point, 4 a direction square to
/// another, 5 a plane of the thing through a point, 6 a direction at an angle
/// to another, 7 a point a set way from a point, 8 from a line), then `own`,
/// `at` or `onto`, `normal` or `way`, and the angle or the distance of one
/// that has one; the `pose` it starts from, seven numbers;
/// the `anchor`, the point of it that stays unless a condition moves it; and
/// `pull`, null, or a point of it and the line of sight it is to come to,
/// nine numbers. Tells `answer` 22 numbers: the pose, seven; how many ways it
/// can still move; how many of them are slides, and room for three; and 1 and
/// the axis where it turns about just one. Tells `states` three numbers for
/// each condition: 0 met, 1 met by those before it, 2 in conflict, then by
/// what angle and what distance. 1 where it did, 0 where it could not.
int32_t dm_placement_solve(const double *conditions, size_t count, const double *pose, const double *anchor,
                           const double *pull, double size, double *answer, double *states);

/// Solves a sketch's constraints. Takes `{"geometry": [...], "constraints":
/// [...], "moves": [...], "analyze": bool}` and returns the geometry where the
/// constraints hold, with what the solver made of it, as JSON.
char *dm_sketch_solve(const char *json, char **error);
char *dm_spline_points(const char *json, char **error);

/// Reads the equation a sketch curve is to follow (`y = a*x^2 + c`) and
/// gives `{"form": "graph" | "sideways" | "implicit", "params": ["a", …]}`,
/// or null with why in `*error`.
char *dm_equation_check(const char *text, char **error);

/// Works out what was typed into a number field (arithmetic, functions,
/// units) as a number of `unit`, written as text; an empty `unit` is a plain
/// number. Null, with a message in `*error`, when it does not come to one.
char *dm_calculate(const char *expression, const char *unit, char **error);

/// Reads named values (Calcium text, in scopes each inside another or none)
/// and works out the fields that mention them. Takes `{"scopes": [{"text":
/// "peg diameter = 5 mm", "parent": 0}, …], "formulas": [{"scope": 0, "text":
/// "peg diameter / 2", "unit": "mm"}, …]}` and gives `{"scopes": [{"names":
/// […], "answers": […], "problems": […]}, …], "formulas": [{"value": 2.5} |
/// {"error": "…"}, …]}`.
char *dm_values(const char *json, char **error);

/// Follows rays of light through `solids`, each glass, a mirror or a stop.
/// Takes `{"bodies": [{"kind": "glass", "n": 1.5} | {"kind": "mirror",
/// "reflectance": 1} | {"kind": "stop"}, …], "rays": [[ox, oy, oz, dx, dy, dz],
/// …], "mirrors": [[[face, reflectance], …], …] (faces that are mirrors whatever
/// their solid is, numbered from 1, for each solid), "outside": 1, "detector": {"o": […], "n": […], "x": […], "half": [w,
/// h]}, "bounces": 64}` and returns, as JSON, for each ray: `path`, `end`
/// (`detector`, `stopped`, `escaped`, `lost`), `body`, `weight`, `at` (where
/// it crossed the detector), `dir` and `length` (optical).
char *dm_optics_trace(const DMSolid *const *solids, size_t count, const char *json, char **error);

/// The temperatures heat settles to by conduction through `solids` and the
/// medium between them, on a grid of cubes. How much of each cell each solid fills
/// is measured, so that one thinner than a cell conducts as its real thickness
/// does. Takes `{"origin": [x, y, z], "cells": [nx, ny, nz], "spacing": mm,
/// "conductivity": [W/(m·K), …], "power": [W, …], "fixed": [°C | null, …],
/// "contact": m²·K/W, "edge": "convection" | "fixed" | "insulated", "h":
/// W/(m²·K), "ambient": °C}`, each list by a solid's place in `solids` counted
/// from 1, the medium's first. Returns, as JSON, `bodies` (each `cells`,
/// `unsettled`, `min`, `mean`, `max`, `out`, `followed`, `thin`), `flows`
/// (`[from, to, watts]`), `powerIn`, `powerOut`, `imbalance`, `iterations`,
/// `residual` and `converged`; writes which solid each cell is counted as into
/// `bodies` and each cell's temperature into `temperatures`, unless they are
/// null: NaN where nothing settles it.
char *dm_thermal_study(const DMSolid *const *solids, size_t count, const char *json, uint16_t *bodies,
                       float *temperatures, char **error);

/// How far `solids` bend and how hard they are stressed under the loads and
/// fixtures `json` gives (the `Ask` in Kernel/src/structural.rs). Returns the
/// report as JSON; writes which solid each cell's element is counted as into
/// `bodies` and, for each node of the grid, nine floats into `nodes`: the
/// displacement in mm and the stress in MPa (xx, yy, zz, yz, xz, xy), NaN for
/// a node of no element. Either may be null. `told`, unless it is null, is
/// called on the calling thread with how far the study has got, from zero
/// to one and never back, and with `context`; it returns whether to go on,
/// and false stops the study where it is, which then fails with the message
/// "stopped".
char *dm_structural_study(const DMSolid *const *solids, size_t count, const char *json, uint16_t *bodies,
                          float *nodes, bool (*told)(double, void *), void *context, char **error);

/// How `solids` ring, take a shock, are shaken or are dropped, as `json` says
/// (the `DynamicAsk` in Kernel/src/structural/dynamics.rs). Returns the
/// report as JSON; writes which solid each cell's element is counted as into
/// `bodies` unless it is null; puts in `*values` the numbers for each node
/// that is an element's, in the order of the nodes, `*length` of them: the
/// report's `fields` sets of nine (displacement in mm, stress in MPa) for
/// each node, then its `extra` numbers for each node. Release them with
/// dm_values_free. `told` is as dm_structural_study's.
char *dm_dynamic_study(const DMSolid *const *solids, size_t count, const char *json, uint16_t *bodies,
                       float **values, size_t *length, bool (*told)(double, void *), void *context, char **error);

/// Releases what dm_dynamic_study put in `*values`.
void dm_values_free(float *values, size_t length);

/// The solids of an OpenCascade BREP file, the form FreeCAD stores a shape in,
/// as STEP text for `dm_op`'s `step`. A shape can be placed as a whole, which
/// is where FreeCAD keeps an object's Placement; `placed` says whether the
/// solids go there or stay where they were made. Null, with a message in
/// `*error`, where the file is not one or has something in it that is not read.
char *dm_brep_to_step(const char *brep, const char *name, bool placed, char **error);

/// Which edges of `solid` lie where the edges of the OpenCascade shape `brep`
/// that `json` numbers do (`[17, 20]`, as FreeCAD counts them from 1): JSON
/// `[[place, …], …]`, the places in dm_solid_topology's list of edges, from 1,
/// and none for an edge that is not found whole.
char *dm_solid_stored_edges(const DMSolid *solid, const char *brep, const char *json, char **error);

/// What the edges `json` numbers (`[3, 7]`, by their place in dm_solid_topology's
/// list of edges, from 1) of `solid` are: JSON, a line's ends, a circle's ends,
/// center, axis and radius, or points along anything else; null for no edge.
char *dm_solid_edge_curves(const DMSolid *solid, const char *json, char **error);

/// The faces each edge of the OpenCascade shape `brep` bounds, as JSON
/// `[[face, …], …]`: for FreeCAD's "Edge4", at index 3, the numbers of the
/// faces it lies on, lowest first, as FreeCAD counts them from 1.
char *dm_brep_edge_faces(const char *brep, char **error);

/// Where the part of a BREP file that FreeCAD calls `element` ("Edge4",
/// "Face81") is, as JSON `[[x, y, z], …]`: an edge's two ends, from the one it
/// starts at, or every corner of a face. `placed` is as for `dm_brep_to_step`.
char *dm_brep_element(const char *brep, const char *element, bool placed, char **error);

/// What the faces of STEP text imported as the feature `name` were called when
/// an import's faces were counted in the file's order (`name.face_3`) or kept
/// the names their file gave (`Pad.e1`), each with its name now: JSON
/// `[[old, new], …]`, in the file's order. Null, with a message in `*error`,
/// where the text does not read.
char *dm_step_face_names(const char *step, const char *name, char **error);

/// The solids of STEP text read as the feature `name`, or with `piece` (null
/// for all) the one solid of the file it names: one of those
/// `dm_step_pieces` lists. The file is read once for all its pieces, however
/// many threads ask at once. What `dm_op`'s `step` makes, without the text
/// going through JSON.
DMSolid *dm_step_read(const char *step, const char *name, const char *piece, char **error);

/// Each solid of STEP text, which a feature of its own can import alone, in
/// the order the file places them: JSON `[{"piece", "name", "instance",
/// "color"}, …]`, with what tells it from the others, the name of its
/// product or null, the names of the uses that place it from the root down,
/// and the color that covers most of it or null.
char *dm_step_pieces(const char *step, char **error);

/// The solid with flat faces a file of triangles makes: `point_count` corners
/// (x, y, z each, in millimeters, in place), the loops' corners one after
/// another, how many corners each loop has, and how many loops each face has,
/// its outline first and then its holes. Faces are named f1, f2… in order.
DMSolid *dm_mesh_solid(const double *points, size_t point_count, const uint32_t *corners, size_t corner_count,
                       const uint32_t *loop_sizes, size_t loop_count, const uint32_t *face_loops, size_t face_count,
                       const char *name, const DMStop *stop, char **error);

/// Lets go of the STEP files `dm_step_read` and `dm_step_pieces` keep while a
/// build reads their pieces: one asked for later is read again.
void dm_step_forget(void);

/// The solid as STEP AP214 text.
char *dm_solid_step(const DMSolid *solid, const char *name, char **error);

/// `count` solids, each moved by its own twelve numbers of `placements` (the
/// three rows of a rotation, each with its shift), as one shape in
/// OpenCascade's BREP text, the form FreeCAD stores a shape in: every surface
/// and curve as it is, nothing faceted. `location`, null or twelve numbers,
/// is written as where the shape stands over and above that. Fails, saying
/// what with, for a solid with a surface or curve that text has no form for.
char *dm_solids_brep(const DMSolid *const *solids, const double *placements, size_t count,
                     const double *location, char **error);

/// Tessellates for display: faces within `linear` mm of their surfaces, or the
/// kernel's own default when `linear` is not positive.
DMMesh *dm_solid_mesh(const DMSolid *solid, double linear, char **error);
void dm_mesh_free(DMMesh *mesh);

size_t dm_mesh_vertex_count(const DMMesh *mesh);
/// Three floats per vertex.
const float *dm_mesh_positions(const DMMesh *mesh);
const float *dm_mesh_normals(const DMMesh *mesh);
/// One per vertex: the face it belongs to, from 1.
const uint32_t *dm_mesh_vertex_faces(const DMMesh *mesh);
size_t dm_mesh_index_count(const DMMesh *mesh);
const uint32_t *dm_mesh_indices(const DMMesh *mesh);
/// Edge polylines as separate segments: six floats each.
size_t dm_mesh_segment_count(const DMMesh *mesh);
const float *dm_mesh_segment_positions(const DMMesh *mesh);
/// One per segment: the edge it traces, from 1.
const uint32_t *dm_mesh_segment_edges(const DMMesh *mesh);
/// The names each face carries and the faces each edge joins, as JSON. Owned
/// by the mesh.
const char *dm_mesh_topology(const DMMesh *mesh);

#ifdef __cplusplus
}
#endif

#endif
