# Stress

A static stress study predicts displacement and stress under steady loads. For solver scheduling and results, see [Studies](studies.md). For natural frequencies and shock response, see [Dynamics](dynamics.md).

See [Studies](../cadmium/studies.md#stress) for the Cadmium syntax.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../screenshots/Dimensional-Stress-dark.avif">
  <img src="../screenshots/Dimensional-Stress.avif" alt="The Widget's stress study: the parts drawn see-through, with the most stressed half a percent of them solid around the foot of the shaft">
</picture>

## Physics

The solver assumes linear elasticity and static equilibrium.

- **Equilibrium** requires ∇·σ + b = 0 in each part. The body force per unit volume is b = ρa.
- **Small strain** uses ε = ½(∇u + ∇uᵀ). The solver evaluates the equations on the undeformed geometry and keeps load directions fixed.
- **Isotropic elasticity** relates stress to strain through σ = λ tr(ε) I + 2µ ε, where λ = Eν/((1+ν)(1−2ν)) and µ = E/(2(1+ν)).
- **Thermal expansion** contributes to the total strain ε = ε_mech + α ΔT I. The temperature difference ΔT is relative to the stress-free temperature.

E, ν, α, density and strength come from each part's material: see
[Materials](materials.md). A part with none is taken to be aluminum 6061, and the study
says so.

It gives the displacement u and the stress σ at every node. From σ come the von Mises
stress, σ_vm = √(½[(σ₁−σ₂)² + (σ₂−σ₃)² + (σ₃−σ₁)²]), and the principal stresses σ₁ ≥ σ₂ ≥
σ₃. The parts can be colored by von Mises stress (the default), the largest or smallest
principal stress, the displacement or its x, y or z part, or the factor of safety.

### Yield and factor of safety

What a part is judged by depends on how its material fails.

| Material | Judged by | Factor of safety |
|---|---|---|
| Ductile: metals and most plastics | von Mises stress against its yield strength | σ_yield / σ_vm |
| Brittle: glass, silicon, ceramics, cast iron, PMMA | Largest principal stress against its design strength in tension (Rankine) | σ_design / σ₁ |

For a brittle part only tension counts: one squeezed everywhere has nothing to break it.

**A factor of safety to keep** can be asked of the parts. The yield stripes then mark
where a part is stressed past its strength over that factor: with 2, aluminum 6061 is
striped past 138 MPa. The least factor is red under what is asked, and orange with less
than half as much again to spare. It is a way of showing the answer, so changing it solves
nothing. Marking can be turned off, for a study whose only yielding is a singular corner.

## Fixtures

- **Fixed** holds the nodes at a face in all three directions: a bolted bore, a welded or
  clamped end.
- **Roller** holds only the direction square to the face, so the face slides in its own
  plane. It is a frictionless floor, or a plane of symmetry: a quarter of a symmetric part
  on two such faces gives the answer of the whole in a quarter of the cells. It holds a
  single component of a node, so it is offered only for flat faces square to an axis.

A face is found on the grid by sampling its triangles more finely than the cells. Each
sample holds the nodes of the element it falls in that are within three quarters of a cell
of it, which makes a layer about one cell thick.

## Loads

- **Force**: a total in newtons, spread evenly over the area of everything it is on. Each
  sample of the faces passes its share to its element's nodes by trilinear weights, so the
  total is exact and its line of action runs through the faces' centroid.
- **Pressure**: in MPa, into each face along its own normal, so it follows a bore.
  Negative pulls.
- **Acceleration**: on the study, gravity for instance, giving each element ρa times its
  volume.

A selected force has two turning arrows on the model, which aim it in steps of 5° and keep
its size. Nothing is built while one is dragged, since every step would be another study:
the arrow shows where the force points, and letting go writes it as one step.

## Where parts touch

Parts that touch fill neighboring cells and are found by that alone. The study says how
all such pairs hold each other, and a pair can be given its own way over it.

| Contact | Pressed | Along the face | Pulled |
|---|---|---|---|
| Bonded, the default | Bears | Holds | Holds |
| Frictionless | Bears | Slides freely | Comes apart |
| No tension | Bears | Holds | Comes apart |

**How it is solved.** Where two parts meet other than bonded, the touching layer of cells
in the part with more cells becomes a contact layer, since a cell lost there matters
least. Each layer cell has a normal, toward the other part's cells and smoothed over its
neighbors. A frictionless cell is stiff along that normal only: D = E a aᵀ, with a = n⊗n
written as a strain. A no-tension cell keeps its part's own material. An open cell has no
stiffness.

The solve begins with every layer cell closed and repeats. A closed cell in tension opens,
and an open cell whose sides have come together, less its thermal growth, closes, until
none changes or 30 rounds have passed. Stresses in the layer are left out of the readout,
being the contact's and not the part's. The report says how much of each contact came
apart.

**What nothing holds** is found before solving, by which elements reach a held node, and
again whenever contacts open. The part is named ("Arm is not held: …") rather than solved
as a singular system.

## Thermal expansion

A stress study can take its temperatures from a [thermal study](thermal.md). The heat is
solved first; the stress study waits for it and is solved again when it changes. Each
stress cell takes the temperature at its center. The free expansion α ΔT is put on as the
forces that would hold it back, and stress is read from the strain less α ΔT, so a part
free to grow is unstressed and one held is squeezed.

- The parts are free of stress at the heat study's ambient unless a temperature is given.
- A material with no expansion coefficient expands by nothing, and the study names it.
- One heat study is solved at a time: with this study open, the one it takes its
  temperatures from. A heat study that is gone, suppressed, failed or not the one being
  solved is said to be.

## How it is solved

**Elements.** Every cube with material in it is an 8-node hexahedron. Its stiffness and
weight are scaled by how full it is, as the finite cell method does, down to 1 %, under
which it is no element. A plain trilinear cube locks in bending, which makes a beam a few
cells thick far too stiff. Wilson's **incompatible modes** cure it: the bubble functions
1−ξ², 1−η² and 1−ζ² in each displacement, condensed out of each element. On undistorted
cubes they pass the patch test and bend exactly, so a beam three or four cells thick
deflects correctly.

Stress is recovered at the corners of each element, not at its middle, which is half a
cell inside the surface. It is averaged at each node, weighted by how full the elements
are.

**Solver.** K u = f is solved by conjugate gradients preconditioned with a geometric
multigrid V-cycle.

| Part | What it does |
|---|---|
| Fine level | Matrix-free: K u element by element from one cube matrix for each material, gathered by node so that each thread writes only its own |
| Coarse levels | A cell is eight of the level below, with the Galerkin product PᵀKP as its matrix. That is exact on a regular grid, fixtures included |
| Smoother | Damped Jacobi on each node's 3 × 3 block, two sweeps down and two up. Symmetric, as conjugate gradients needs |
| Damping | 1.2 over the largest eigenvalue of D⁻¹K, found for each level by 15 rounds of the power method |
| Coarsest level | Dense Cholesky, up to 3000 unknowns; past that it is relaxed. A vanishing pivot means the parts can still slide or turn, and the study says so |
| Stop | Residual at 10⁻⁸ of the load, or 2000 steps, which only an ill-posed study reaches |

The damping is measured because no fixed one will do. The eigenvalue grows as ν nears ½,
and a fixed 0.6, which suits steel, diverges on aluminum and plastics.

**Size.** At the default 96 cells a bracket has about 50,000 elements and 180,000
unknowns, in 25 MB. A million elements take about 300 MB. The step count hardly depends on
size.

**Progress** is told as 2 % for cutting the grid, up to 18 % for the coarse levels, then
by how far the residual has fallen toward its tolerance on a logarithmic scale, raised to
the power 0.75. That power is what makes the ring run evenly.

## How it is checked

Kernel tests in `Kernel/src/structural/tests.rs` build real solids, cut them by the same
rays, and compare the answer with a closed form. The first cases converge in 12 to 18
steps.

| Case | Quantity | Solver | Closed form | Error |
|---|---|---|---|---|
| Aluminum cantilever 100×10×10 mm, 100 N at the tip, 1.25 mm cells | Tip deflection | 0.5714 mm | 0.5759 mm, PL³/3EI + PL/κGA, κ = 5/6 | −0.8 % |
| | σxx at x = 20, 50, 80 mm | 48.00, 30.00, 12.00 MPa | 48, 30, 12 MPa, Mc/I | 0.0 % |
| | σxx at the fixed root | 65.7 MPa | 60 MPa | Singular corner |
| The same under its own weight | Tip deflection | 0.000568 mm | 0.000568 mm, wL⁴/8EI | 0.0 % |
| Aluminum bar 50×10×10 mm on rollers, 1000 N | Stretch | 0.007125 mm | 0.007143 mm, FL/EA | −0.3 % |
| | Axial stress | 10.000 MPa | 10 MPa | 0.0 % |
| Lamé cylinder, a = 10, b = 20 mm, 10 MPa inside, 0.25 mm cells | Bore growth | 0.00281 mm | 0.00281 mm | 0.0 % |
| | σθ at the bore | 15.96 MPa | 16.67 MPa, p(b²+a²)/(b²−a²) | −4 % |
| | σθ at r = 15 mm | 9.28 MPa | 9.26 MPa | +0.2 % |
| Plate with a hole, d/W = 0.25, quarter model on rollers, 0.25 mm cells | σxx at the hole's edge | 30.65 MPa | 32.29 MPa, Heywood: K_t = 2 + (1 − d/W)³ = 2.42 on the net section | −5 % |
| N-BK7 plate 60×20×4 mm, cantilever, 20 N at the tip, 0.5 mm cells | σ₁ on top at x = 15, 30, 45 mm | 16.742, 11.235, 5.638 MPa | 16.875, 11.25, 5.625 MPa, 6P(L−x)/bt² | −0.8 % to +0.2 % |
| The same squeezed end to end, 800 N | Largest σ₁ | Under a tenth of von Mises | 0 | Nothing to break |
| Steel bar 40×8×8 mm between rollers, warmed 100 K | Axial stress | −235.75 MPa | −235.75 MPa, −EαΔT | 0.0 % |
| The same held at one end | Growth | 0.04600 mm | 0.04600 mm, αΔTL | 0.0 %, unstressed |
| Steel under aluminum, each 60×2×1 mm, warmed 100 K, 0.25 mm cells | Curvature | 0.8414 /m | 0.8408 /m, Timoshenko | +0.07 % |
| PEEK on aluminum, 10 mm blocks, quarter model, pressed by 1 MPa | PEEK's spread just above the joint, frictionless | 0.00108 mm | 0.00108 mm, νpx/E | 0 % |
| | The same, bonded | 0.00054 mm | Held back by the aluminum | |
| The same pulled by 1 MPa | Frictionless or no tension | The PEEK comes away and is named | | |
| | Bonded | Reaction 1 MPa × area | | Within 6 % |

Another kernel test holds a bolted bracket under 50 steps whatever it is made of: 17, 18,
21 and 32 steps at ν = 0.29, 0.33, 0.40 and 0.46.

### The bracket

`Tests/Fixtures/Bracket-Stress.dimensional` is an aluminum bracket with a base 60 × 50 ×
6 mm, held in the bores of two 6.6 mm holes. An arm 12 × 20 × 80 mm stands on it, and
200 N pushes the arm's top face in −x. At 96 cells it is a grid of 80 × 64 × 112 cells of
0.896 mm, solved in 20 steps and about 3 s.

By hand, the arm is a cantilever with I = bh³/12 = 2880 mm⁴ and c = 6 mm, so its tension
face carries σ = 200 (86 − z) · 6 / 2880 MPa. Alone it bends 0.172 mm at the top, with
0.003 mm of shear, and the base tilting under 16 N·m adds roughly 0.05 mm.

| | Solver | By hand |
|---|---|---|
| σzz on the tension face at z = 16 mm | 30.51 MPa | 29.17 MPa |
| at z = 26 mm | 26.24 MPa | 25.00 MPa |
| at z = 46 mm | 17.48 MPa | 16.67 MPa |
| at z = 66 mm | 8.74 MPa | 8.33 MPa |
| The arm's top moves | 0.231 mm | About 0.23 mm |
| Reaction at the bolts | (200, 0, 0) N | (200, 0, 0) N |
| Largest von Mises stress | 114 MPa at (36.7, 34.9, 7.2) | 33 MPa nominal at the root |
| Least factor of safety | 2.41 | 8.3 on the nominal stress |

The stress is about 5 % high all the way up because the arm's faces fall inside cells and
not on planes of nodes, so its section is a little thin. The 114 MPa is at the sharp
corner where the arm meets the base, a singularity. A `StructuralTests` test holds σzz at
26 and 46 mm within 6 %.

The scenario `structural` solves it in the app, then again with ten times the load, for
the stripes on the surface and on a cut, and with twice the load and a factor of safety of
5 to keep, where nothing yields and the foot of the arm is striped past 55.2 MPa.

## Limitations

- No plasticity, buckling, large rotation or friction. The factor of safety says where
  yield begins, not what follows.
- **Peaks at sharp inside corners are singular**: they grow as the grid is refined, in any
  finite element model. A real part has a fillet there. The least factor of safety
  includes them, so it is conservative.
- **Peaks on curved faces** depend on resolution, and the staircase leaves single-node
  spikes: the plate with a hole reports 41.9 MPa against a true peak near 32. Refine until
  the peak settles, and trust the colors and the probe over the largest value.
- The largest value is at a node, which by an inside corner lies just outside the solid,
  while the colors, the probe and the stripes are read on the surface and peak lower. At
  four times its load the bracket reports 458 MPa and a factor of 0.60 with only a speck
  striped. Where no stretch of the surface is over, nothing is striped, and the warning
  says it is just under the surface.
- A contact lies within a cell of where the parts really meet.
- Fixtures and loads are on whole faces. There is no point load, remote load or moment,
  bolt preload or spring support. A bolt is modeled by fixing the bore it passes through,
  or by bonding what it clamps.
- A part cannot be given a yield strength of its own, apart from its material's.

## Source files

| File | What is in it |
|---|---|
| `Kernel/src/structural.rs` | Elements, fixtures, loads, contacts, multigrid and conjugate gradients |
| `Kernel/src/structural/tests.rs` | The checks above |
| `Sources/Core/Structural.swift` | The study and its conditions, setting it up, reading its results, highlight, isosurface |
| `Sources/App/StructuralPanel.swift` | Its Inspector, report and legend |
| `Sources/App/StructuralScenario.swift` | The scenarios `structural` and `mechanical` |
| `Sources/App/PlacementGizmo.swift` | The arrows that aim a force |
| `Tests/CoreTests/StructuralTests.swift` | Tests through the evaluator |
