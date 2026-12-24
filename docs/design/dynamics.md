# Dynamics

A modal study calculates natural frequencies and mode shapes. Shock and random vibration studies apply acceleration through the mounts. A drop study simulates impact with a hard floor. The elements, multigrid solver and fixtures are those described in [Stress](stress.md), though a drop has no fixtures. See [Studies](studies.md) for scheduling and results.

See [Studies](../cadmium/studies.md#modes-shock-vibration-and-drop) for the Cadmium syntax.

## The kinds

| Study | Excitation | Results |
|---|---|---|
| Modes | Free vibration | Frequencies, shapes, each mode's share of the mass, its Q |
| Shock | A pulse of acceleration through the fixtures, or a shock response spectrum | Stress, displacement and acceleration in time, and the worst of each |
| Random vibration | A random acceleration through the fixtures, given as a spectral density | RMS and 3σ stress, displacement and acceleration |
| Drop | Impact with a rigid floor | Stress and displacement in time, contact force and rebound velocity |

Each is a study of its own, and New Study of These Parts in the Inspector begins one from
the study that is open, with that study's fixtures copied in. A drop has no fixtures,
since nothing holds the parts as they fall. Only a stress study takes loads, contacts or
warmth. The usual resolution is 48 cells along the longest side, against 96 for stress.

What can color the parts, the first being the default:

| Kind | Quantities |
|---|---|
| Modes | Displacement and von Mises stress, both relative to the most |
| Shock | Peak von Mises stress; stress and displacement at the moment shown; peak acceleration; factor of safety |
| Random vibration | 3σ von Mises stress; RMS displacement and acceleration; factor of safety at 3σ |
| Drop | Peak von Mises stress; stress and displacement at the moment shown; factor of safety |

**Playing.** A mode swings, and a shock or a drop runs over a few seconds and starts
again. The vertices are rewritten each frame from a few shapes and their weights at that
moment, so nothing is built or solved while they play. Paused, the parts hold at the
moment shown, which is the worst unless another is picked. A random response has no one
moment to show, and neither has a shock given as a spectrum, so neither plays. A
vibration's parts are not drawn moved at all: its displacements are spreads with no
direction. Nothing plays while the isosurface is shown.

## Equations

Linear elasticity with inertia: M ü + C u̇ + K u = f(t). K is the stress study's
stiffness. M is lumped: each cell's mass goes an eighth to each corner. A diagonal M makes
the drop cheap, and it makes a grid of cubes ring a little low, which partly offsets the
cubes' stiffness.

**Base excitation.** A shock or a vibration comes in through the fixtures, which move
together with acceleration a(t) along a direction r. The parts are followed relative to
them, under the load −M r a(t).

## Modes

The lowest solutions of K φ = ω² M φ, with φᵀMφ = 1. A mode's **participation** along r is
Γ = φᵀMr, and Γ² is its **effective mass**, the share of the moving mass that a shake that
way puts into it. Over every mode the shares sum to the moving mass, so the modes found
should hold most of it in the direction that matters. The Inspector lists each mode's
share, and the sum.

They are found by **LOBPCG** (Knyazev's locally optimal block preconditioned conjugate
gradients). Each step passes every unconverged mode's residual through one multigrid
V-cycle, and takes the best combination of the modes, those corrections and the last
step's change.

- **The block** is a quarter more modes than asked, and at least three more. A mode is
  done when its residual is a hundred-thousandth of its size.
- **The start** is random guesses smoothed twice, made M-orthonormal after each smoothing
  and topped up with fresh guesses where directions were lost. Where parts are slender and
  far apart in stiffness, such as plastic holding glass, two smoothings without this fold
  most of the block into a few directions, and the modes come out wrong.
- **A stall** ends it: within a hundred times the tolerance, frequencies are already good
  to about its square, so a residual that has not halved in 40 steps is not worked at to
  the limit of 400. The study says the modes had not settled.
- **Parts nothing holds** have six rigid motions that K does not resist. They are left out
  of every guess and counted in the report. The multigrid works on K + αM, with α a
  millionth of the stiffest element's own frequency squared, so that its coarsest grid can
  be solved.
- **Kept in memory**: the six most recent sets, within a gigabyte, under everything they
  were found from. A shock or vibration of the same parts, held the same way, takes them
  to the last bit. A study asking for another number of modes finds its own, so that what
  a study finds never depends on what was studied before it.

## Damping

Each mode is damped by a share of critical ζ_i = η_i/2 + ζ. η_i is the loss factor its
materials and the heat flowing in it give, and ζ is the study's Added Damping, for what
the materials do not lose: joints, mounts and air. Its Q is 1/(η_i + 2ζ).

The usual 2 % is low for a bolted assembly, which in air measures a Q of 20 to 50, so it
errs toward more response. Set it to 0 % for a part rung alone. A shock given as a
response spectrum adds none, since the spectrum has its own.

**What the materials lose.** Each material has a loss factor η, the energy a cycle turns
into heat over 2π times the energy it springs back with. Alone, a part rings with Q = 1/η.
In an assembly a mode loses what each part's material loses of the strain energy stored
there, the **modal strain energy method**: η_i = Σ_b s_ib η_b + η_heat,i, with s_ib from
½ φᵀKφ summed over part b. The figures are in [Materials](materials.md), typical and good
to a factor of a few.

**What flowing heat loses.** As a mode rings, what it squeezes warms and what it stretches
cools, by θ_ad = −αT₀ tr σ/ρc. Heat flowing between the two is lost for good. The kernel
solves (K + iωC) θ = iωC θ_ad on the cells' nodes at the mode's own frequency, here with K
the conductance and C the heat capacity, by conjugate gradients for a complex symmetric
matrix. The heat lost each cycle is (π/ω) ∫k|∇θ|²/T₀. It needs nothing beyond the
materials' own figures.

The loss peaks at about Δ/2, with Δ = Eα²T₀/ρc, when heat crosses the part in about a
cycle: for a part h thick in bending, near f = πχ/2h², with χ = k/ρc. For aluminum 10 mm
thick that is about 1 Hz, so at kilohertz it adds a tenth of what the metal loses. It
matters for sheet and flexures a fraction of a millimeter thick, in stiff materials that
lose little of their own: silicon's Q is 10 000 at the peak against a million. Plastics
barely conduct, and lose far more on their own.

### Plastics

A plastic's stiffness and loss change with how fast it is strained and how warm it is.
Each mode takes its plastics as they are at its own frequency and the study's temperature.
The model is a sum of Cole–Cole relaxations, one for each of the plastic's transitions:

  E*(ω, T) = E_g (1 − Σ_k w_k / (1 + (iωτ_k(T))^a_k))

Relaxation k takes a share w_k of the glassy modulus where strain is slower than it
relaxes, and its breadth a_k spreads that over decades of frequency. τ_k moves with
temperature by Arrhenius's law for a secondary transition. A glass transition moves by
Williams, Landel and Ferry's shift, log a_T = −17.44 (T − T_g)/(51.6 + T − T_g) above it,
and goes on below it with the same slope. E_g is set so that the stiffness at 1 Hz and
23 °C is the material's Young's modulus, which leaves a stress study unchanged. Every term
is causal, so stiffening follows from loss: d ln E′/d ln f ≈ 2η/π. A plastic that loses
0.03 is 10 % stiffer at 1 kHz than at 1 Hz. The transitions of each plastic are in
[Materials](materials.md).

The modes are solved once, with every material at its Young's modulus. Each frequency is
then moved by Rayleigh's quotient, the shape kept, until frequency and stiffness agree:
f_i = f_i,solved √(Σ_b s_ib E′_b(f_i)/E_b). A shock or a vibration takes the mode's
stress, stiffness and damping there. The kernel is given each plastic's stiffness and loss
from 0.1 Hz to 1 MHz, ten points to a decade.

### Shaken at the base

The Inspector plots the **apparent mass** against frequency along x, y and z: the force
the base feels for each unit of acceleration, as a shaker's force gauge reads it.

  M(f) = M − Σ_i m_i + Σ_i m_i (1 + iη_i) / (1 − f²/f_i² + iη_i)

M is the parts' whole mass, m_i a mode's effective mass along that axis, and η_i here all
that damps the mode. Slow, the base feels M; at a mode, about m_i Q_i. The modes are
summed as complex numbers, so the dips between them are as real as the peaks. The curve
runs from a third of the lowest mode to a quarter past the highest, evenly on a log scale
and thick across each peak. Along it each plastic takes its modulus at every frequency.
Right-click it to copy or save its figures. Parts nothing holds have no base, and no
curve.

## Shock

Each mode is an oscillator, q̈_i + 2ζ_iω_i q̇_i + ω_i² q_i = −Γ_i a(t), **stepped
exactly** for an acceleration that runs straight between samples, by Nigam and Jennings's
coefficients (Chopra, Table 5.2.1). The step is a two-hundredth of the pulse, and at most
a twentieth of the fastest mode's period. The parts are followed through the pulse and for
one and a half periods of the slowest mode after.

- **Modes not found** answer quasi-statically. The static response to a steady
  acceleration, K⁻¹Mr, less what the modes found give of it, Σ Γ_iφ_i/ω_i², is one more
  shape that follows −a(t) itself: the **missing-mass correction**. Without it a stiff
  part under a long pulse reads low.
- **The worst** is taken over 200 to 1500 moments, eight to a period of the fastest mode
  that matters. The peak von Mises stress at each node is its largest over all of them,
  and the factor of safety comes from it. The acceleration is absolute, the base's plus
  the part's own.
- **A response spectrum** has no history. Each mode's peak is Γ_iφ_i S(f_i)/ω_i², combined
  by the square root of the sum of squares (SRSS), with the missing mass at the spectrum's
  last value, its zero-period acceleration.

## Random vibration

Each mode's response to the base is H_i(f) = −Γ_i/(ω_i² − ω² + 2iζ_iω_iω), and the missing
mass follows with H = −1. Every quantity at a node is a sum over the modes, and its mean
square is ⟨x²⟩ = Σ_k Σ_l x_k x_l ∫Re(H_k H_l*) S(f) df, **with every cross-term kept**.
Modes close together, such as a square arm's two first bendings, are correlated, and SRSS
would read them low. The integrals are taken once, on a log grid denser about each peak,
so a node costs only a small quadratic form.

**Von Mises stress** is not linear in the stress. Segalman's method gives its mean square
exactly from the covariance of the six stress components, ⟨σ_vm²⟩ = tr(AΣ), with A the von
Mises form. The parts are colored by three times its root and judged against that. A
Gaussian response passes 3σ 0.3 % of the time.

The Inspector gives the input's RMS, the most any point is shaken, and **Miles's
equation** as a check, √(π/2 · f · Q · S(f)) for the mode the base drives most. It is
given only when that mode is inside the spectrum's band and holds at least 5 % of the
moving mass. The spectrum a new study starts with is NAVMAT P-9492, 6.06 g RMS.

## Drop

The parts reach the floor at v = √(2gh) and are followed from there by explicit central
differences. Nothing is solved, so a step is one pass over the elements.

- **The step** is nine-tenths of the stable limit, which **Irons's bound** gives from each
  element's own largest frequency.
- **Turning.** A linear brick turned through an angle reads strain that is not there. Each
  element's rotation, the polar part of its deformation found by Newton's iteration, is
  taken out before its stiffness acts and put back after (corotational bricks). The
  elements are otherwise the stress study's.
- **Damping.** The grid's own fastest ringing, one cube against the next, would swamp the
  stress. Damping of βK with β = 0.1/ω_max takes it out: 5 % of critical at the grid's
  highest frequency, and in proportion less below it.
- **The floor** is a plane square to the fall, through the first point to reach it. A node
  that would pass it is put back and loses its speed into it, and what the nodes lose is
  the floor's force. Nothing gives or slides, and the parts may leave and land again.
- **It runs** until the parts have left and rung for three times as long as they were on
  the floor, and at least a millisecond. About fifty moments are kept to play.
  Displacements are shown relative to the center of mass.

It gives the speed at landing, the time on the floor from first touch to last, the floor's
force in time, how hard the parts were slowed on average, their speed on leaving and the
energy they keep. The average is the usual g figure of a drop. The largest force is the
front of the wave the floor sends up the parts, ρcAv on a flat face, and far more.

A floor that does not give, met squarely, is the worst of drops. A floor that gives a
little, or a landing on an edge, slows the parts over longer and stresses them less.

## How it is checked

Kernel tests in `Kernel/src/structural/dynamics/tests.rs`. The cantilever is aluminum, 100
× 10 × 10 mm.

| Case | Solver | Closed form |
|---|---|---|
| Half-sine through an undamped oscillator whose period is 1.25 pulses | 1.768 × static | 1.77 |
| Cantilever's first bending | 820.2 Hz | 822.5 Hz, Euler–Bernoulli |
| Its second bending | 4919 Hz | 5155 Hz; shear lowers it at L/h = 10 |
| Its first bending pair's share of the mass | 61.6 % | 61.3 % |
| Free bar 100 × 20 × 10 mm: rigid motions left out | 6 | 6 |
| Its first free–free bending | 5058 Hz | 5234 Hz, Euler–Bernoulli; shear again |
| Cantilever under a 50 ms half-sine | 1.011 × steady | 1, quasi-static |
| Under a 0.97 ms half-sine, 0.8 of its period | 1.780 × steady | About 1.77 |
| White noise through its root, the tip's RMS | 0.01032 mm | 0.01033 mm, Γφ√(S₀/8ζω³) |
| Root half's share of strain energy, first bending | 94.6 % | 94.9 % |
| Second bending | 57.3 % | 55.9 %; shear again |
| Twisting, and stretching | 81.7 % | 81.8 %, ½ + 1/π |
| Material loss of 0.04 against 2 % added damping | The same to 10⁻⁵ | The same, ζ = η/2 |
| Material 21 % stiffer at every frequency | Modes 1.1 times as high, to 10⁻⁹ | √1.21 |
| Stiffer as the 0.1 power of frequency | 1167.6 Hz | f₀^(1/0.95) = 1167.6 Hz |
| Shaken at random, 21 % stiffer at every frequency against throughout | The same RMS stress to 10⁻⁴ | The same, but for the missing mass |
| Aluminum bar 50 × 5 × 5 mm dropped 1 m on its end: time on the floor | 19.8 µs | 19.6 µs, 2L/c |
| Its mean force on the floor | 1509 N | 1522 N, ρcAv |
| Its speed on leaving | 4.20 m/s | 4.43 m/s; the rest rings |
| Its peak stress | 90 MPa | 61 MPa, ρcv; the grid rings past a sharp front |

Heat flowing across a 10 mm bar bending free–free, against Lifshitz and Roukes's form of
Zener's loss, Δ(6/ξ² − 6/ξ³ · (sinh ξ + sin ξ)/(cosh ξ + cos ξ)), with ξ = h√(ω/2χ):

| ξ | Solver | Closed form |
|---|---|---|
| 0.7, flowing freely | 4.13 × 10⁻⁴ | 4.34 × 10⁻⁴ |
| 2.2, near the peak | 2.15 × 10⁻³ | 2.21 × 10⁻³ |
| 4 | 1.253 × 10⁻³ | 1.258 × 10⁻³ |
| 7 | 4.69 × 10⁻⁴ | 4.69 × 10⁻⁴ |
| 15, barely flowing | 1.13 × 10⁻⁴ | 1.11 × 10⁻⁴ |

`StructuralTests` solves a cantilever of each kind through the evaluator. It holds each
mode's Q to 1/(η + η_heat + 2ζ), and the apparent mass to the 27 g of the beam when slow
and to effective mass times Q, within 5 %, at the first bending. It also checks the
plastics: each is its Young's modulus at 1 Hz and 23 °C, stiffens as 2η/π says to within
10 %, and is softer at 80 °C than at 0 °C. A Delrin cantilever rings 2.6 % above its
solved frequency, and at 80 °C 4 % lower with four times the loss.

### The bracket

The scenario `mechanical` begins each kind from the stress study of
`Tests/Fixtures/Bracket-Stress.dimensional`, on 48 cells. Each takes about 4 s with the
model's build.

| Kind | Result | Check |
|---|---|---|
| Modes | 1356 Hz swaying in x with 33 % of the mass, 1474 Hz in y with 36 %; the base's plate modes at 7.84 to 12.2 kHz | The arm alone rings at 1530 Hz. The base adds a third to its deflection, so 1530 √(0.175/0.231) ≈ 1330 Hz |
| Its damping | Q 24.9 with the 2 % added, about 9100 without; the heat flowing loses 1.0 and 1.6 × 10⁻⁵ | Aluminum alone, 10 000 |
| Shaken along x | The base feels 99.2 g slow, 814 g at the first mode | 32.4 g of effective mass × 25 |
| Shock, 50 g for 11 ms along z | 1.1 MPa at 5.55 ms, shaken up to 50 g | The lowest mode along z is at 8.3 kHz, so it follows as if steady |
| Vibration, NAVMAT P-9492 along z | 6.2 g RMS, 0.41 MPa at 3σ | No mode along z in the band, so hardly amplified |
| Drop, 1 m flat on its base | Lands at 4.43 m/s, 66 µs on the floor, 10 600 g on average, leaves at 2.46 m/s; 407 MPa, factor of safety 0.68 | The peak is at the [singular corner](stress.md#limitations) of the stress study |

In Delrin it rings at 409 Hz, solved at 398 Hz, because Delrin is 3.27 GPa there against
3.1.

### Speed

An optical stack of 30 × 30 × 4 mm, a PEEK base with a 0.3 mm glass window and a 0.5 mm
silicon die, has 650 000 unknowns at 96 cells. Ten modes take 20 s held across its
underside and 24 s held at two pads at one edge. A shock or vibration after either takes 2
to 3 s, the modes being kept. The V-cycles of a block run side by side, a thread each,
because one alone keeps few cores busy on the coarser grids.

## Limitations

- Linear, with small displacements, except that a drop's bricks turn. Contacts are all
  bonded, nothing is warmed, and every material is judged by von Mises stress, brittle
  ones too.
- **Frequencies run a few per cent high** from the cubes' stiffness. The grid must resolve
  the wavelength of the highest mode that matters; refine until the frequency settles.
- **Thin parts.** A part fewer than three cells thick is named, with the resolution that
  would make it three. A glass plate 20 × 6 × 0.3 mm held at one end should ring at
  692 Hz. One cell thick on the cells' faces it gives 698 Hz, but lying half in each of
  two cells 1395 Hz, and across three between 685 and 757 Hz.
- **Modes are only as many as asked for.** Watch the share of the mass they hold. The
  missing-mass term is right only for modes well above the input's frequencies.
- The base moves as one, in one direction. Random vibration is stationary and Gaussian.
  Fatigue is not worked out.
- A response spectrum's modes are combined by SRSS, which reads modes close together a
  little low. CQC would be better.
- Joints are damped by one fraction for all, not one by one. A drop has only the grid's
  damping.
- Metals, glass and ceramics lose the same at every frequency and temperature.
- **Heat flowing** stays in the parts. At a sharp inside corner its loss grows as the
  cells shrink, until they are smaller than the distance heat moves in a cycle, √(2χ/ω),
  0.13 mm in aluminum at 1.4 kHz.
- **Plastics**: nylon is dry as molded. In air it takes up water, which can halve its
  stiffness; model it some 40 °C warmer. Self-heating, creep and strength that rises with
  strain rate are left out. Where a plastic and a metal share a mode, the strain energy
  method holds to a loss factor of about 0.1.
- **A drop is elastic**, onto a rigid floor without friction, at one attitude. Stress past
  yield is marked, but no dent, set or crack is followed, and every material is at its
  Young's modulus.

## Source files

| File | What is in it |
|---|---|
| `Kernel/src/structural/dynamics.rs` | The studies: shock, vibration, participation, damping, the report |
| `Kernel/src/structural/dynamics/modes.rs` | LOBPCG, rigid motions, the modes kept |
| `Kernel/src/structural/dynamics/eigen.rs` | The dense eigenproblems and block arithmetic under it |
| `Kernel/src/structural/dynamics/heat.rs` | Loss by flowing heat |
| `Kernel/src/structural/dynamics/drop.rs` | The explicit drop |
| `Kernel/src/structural/dynamics/tests.rs` | The checks above |
| `Sources/Core/Dynamics.swift` | The kinds and their quantities, reading the results, playing them |
| `Sources/Core/Structural.swift` | The settings they share with stress, and the plastics' relaxations |
| `Sources/App/DynamicsPanel.swift` | Their Inspector and plots |
| `Sources/App/StructuralScenario.swift` | The scenario `mechanical` |
