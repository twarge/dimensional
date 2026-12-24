# Materials

A body's material determines its appearance and physical properties, including density, stiffness, strength and thermal conductivity. Dimensional uses these properties for rendering, mass calculations and simulation.

See [Materials](../cadmium/bodies.md#materials) for the Cadmium syntax.

## What it does

**Each body has one material.** Select the whole body in the Inspector to see its material, color, opacity, emissivity and film coefficient. These five properties apply to the entire piece of stock. Individual features can't override them.

**The Materials sidebar** opens from the toolbar.

- **In This Design** lists materials, the solids that use them, individual weights and the total weight. Solids without an assigned material appear in the list but contribute no weight.
- Browse the library by group. Click a material to see its properties and apply it to selected solids. You can also drag it onto a solid in the canvas or its sidebar row.

**Groups.** The built-in groups are Metals, Plastics, Glass, Ceramics & Crystals, and Other. Custom materials can use these groups or define new ones. A custom group disappears when its last material leaves. Derived materials inherit their base group unless you override it. Both the Inspector's Material menu and the base material picker organize materials by group.

**Custom materials** appear after the built-in entries in each group. Choose **New Material** to define all properties yourself or **Derive** to override selected properties of a base material. Inherited values track changes to the base. Overridden values appear in bold. Click the arrow beside a value to restore inheritance.

Dimensional won't delete a material while a solid uses it or another material derives from it.

## The app's own

Typical handbook figures at room temperature for the grade named. They are good for a mass or a
first estimate, and are no substitute for the data sheet of the stock you buy.

| Material | Grade | Density, kg/m³ | E, GPa | ν | Strength, MPa | Conductivity, W/(m·K) | Expansion, µm/(m·K) | Emissivity |
|---|---|---|---|---|---|---|---|---|
| Delrin | Acetal homopolymer (Delrin 150) | 1420 | 3.1 | 0.35 | 69 | 0.36 | 110 | 0.9 |
| Black Delrin | Acetal homopolymer, black | 1420 | 3.1 | 0.35 | 69 | 0.36 | 110 | 0.95 |
| PEEK | Unfilled PEEK (450G) | 1300 | 3.7 | 0.40 | 98 | 0.25 | 47 | 0.9 |
| Aluminum | 6061-T6 | 2700 | 68.9 | 0.33 | 276 | 167 | 23.6 | 0.09 |
| Polyimide | Unfilled polyimide (Vespel SP-1) | 1430 | 3.1 | 0.41 | 86 | 0.35 | 54 | 0.9 |
| Alumina | 99.5 % alumina | 3890 | 370 | 0.22 | 300 * | 30 | 8.1 | 0.8 |
| Glass | Borosilicate crown (N-BK7) | 2510 | 82 | 0.206 | 40 * | 1.11 | 7.1 | 0.9 |
| Fused Silica | Synthetic fused silica | 2200 | 73 | 0.17 | 50 * | 1.38 | 0.55 | 0.9 |
| N-SF11 | Dense flint (Schott N-SF11) | 3220 | 92 | 0.257 | 40 * | 0.95 | 8.5 | 0.9 |
| Borosilicate | Low-expansion borosilicate (Schott BOROFLOAT 33, as Pyrex is) | 2230 | 64 | 0.20 | 25 * | 1.2 | 3.25 | 0.9 |
| B270 | Clear soda-lime crown (Schott B 270) | 2560 | 71.1 | 0.22 | 40 * | 1 | 9.4 | 0.9 |
| N-BaK4 | Barium crown (Schott N-BAK4) | 3050 | 77 | 0.240 | 40 * | 0.88 | 7 | 0.9 |
| N-BaF10 | Barium flint (Schott N-BAF10) | 3750 | 89 | 0.271 | 40 * | 0.78 | 6.2 | 0.9 |
| N-LaK22 | Lanthanum crown (Schott N-LAK22) | 3770 | 90 | 0.266 | 40 * | 0.75 | 6.6 | 0.9 |
| N-F2 | Flint (Schott N-F2) | 2650 | 82 | 0.228 | 40 * | 1.05 | 7.8 | 0.9 |
| N-SF5 | Dense flint (Schott N-SF5) | 2860 | 87 | 0.237 | 40 * | 1 | 7.9 | 0.9 |
| N-SF6 | Dense flint (Schott N-SF6) | 3370 | 93 | 0.262 | 40 * | 0.96 | 9 | 0.9 |
| N-SF10 | Dense flint (Schott N-SF10) | 3050 | 87 | 0.252 | 40 * | 0.96 | 9.4 | 0.9 |
| N-SF57 | Dense flint (Schott N-SF57) | 3530 | 96 | 0.260 | 40 * | 0.99 | 8.5 | 0.9 |
| S-LAH64 | Dense lanthanum flint (Ohara S-LAH64) | 4300 | 122.4 | 0.294 | 40 * | 0.856 | 6.2 | 0.9 |
| S-TIH53 | Dense flint (Ohara S-TIH53) | 3540 | 96 | 0.266 | 40 * | 1 | 8.8 | 0.9 |
| D-ZK3 | Crown for molding, as molded (CDGM D-ZK3) | 2830 | 97.67 | 0.234 | 40 * | 0.9 | 7.2 | 0.9 |
| D-ZLaF52LA | Dense lanthanum flint for molding, as molded (CDGM D-ZLaF52LA) | 4560 | 115.06 | 0.300 | 40 * | 0.85 | 6.6 | 0.9 |
| Calcium Fluoride | Optical-grade crystal (CaF₂) | 3180 | 75.8 | 0.26 | 36 * | 9.71 | 18.85 | 0.9 |
| Magnesium Fluoride | Optical-grade crystal (MgF₂) | 3180 | 138 | 0.276 | 49 * | 29.4 | 10.5 | 0.9 |
| Barium Fluoride | Optical-grade crystal (BaF₂) | 4890 | 53.07 | 0.343 | 26 * | 11.72 | 18.1 | 0.9 |
| Zinc Selenide | Polycrystalline (ZnSe) | 5270 | 67.2 | 0.28 | 55 * | 18 | 7.1 | 0.9 |
| Germanium | Optical-grade germanium (Ge) | 5330 | 102.7 | 0.28 | 70 * | 58.6 | 6.1 | 0.6 |
| Sapphire | Synthetic sapphire (Al₂O₃) | 3970 | 335 | 0.25 | 275 * | 27.2 | 5.3 | 0.9 |
| PMMA | Optical-grade acrylic (PMMA) | 1180 | 3.2 | 0.37 | 60 * | 0.19 | 70 | 0.9 |
| Quartz | Crystalline quartz | 2650 | 87 | 0.17 | 50 * | 8 | 12 | 0.9 |
| Silicon | Single-crystal silicon, undoped | 2329 | 160 | 0.22 | 120 * | 149 | 2.6 | 0.6 |
| Copper | Oxygen-free copper (C10100) | 8940 | 117 | 0.34 | 70 | 391 | 17 | 0.05 |
| Nylon | Nylon 6/6, unfilled | 1140 | 2.8 | 0.39 | 82 | 0.25 | 80 | 0.9 |
| ABS | ABS, general purpose | 1050 | 2.3 | 0.35 | 40 | 0.17 | 90 | 0.9 |
| PTFE | Virgin PTFE | 2200 | 0.5 | 0.46 | 23 | 0.25 | 120 | 0.9 |
| Steel | Low-carbon steel (1018) | 7870 | 205 | 0.29 | 370 | 51.9 | 11.5 | 0.3 |
| Stainless Steel | Austenitic stainless steel (304) | 8000 | 193 | 0.29 | 215 | 16.2 | 17.3 | 0.3 |
| Brass | Free-machining brass (C36000, half hard) | 8500 | 97 | 0.31 | 310 | 115 | 20.5 | 0.1 |
| Cast Iron | Gray cast iron (ASTM A48 class 30) | 7200 | 100 | 0.26 | 140 * | 46 | 10.8 | 0.44 |
| Wood | Hard maple, kiln dried to about 12 % moisture | 705 | 12.6 | 0.37 | 50 | 0.16 | 4 | 0.9 |

Strength is where the material yields. Marked *, it is a stress to design to in tension, for a
material that breaks before it yields: well under what breaks it. Such a part is judged by its
largest principal stress ([Stress](stress.md)). Emissivity is of a bare, clean surface; painted or
anodized metal radiates like the plastics. Each material also has a specific heat, electrical and
magnetic figures and, where light passes it, an index.

### Glass and crystals

What a material does to light is the material's, and no lens says it. Its index at each wavelength
is by the terms of its Sellmeier equation, n² = 1 + Σ Bλ²/(λ² − C), as its maker publishes them, and
a crystal that passes only some wavelengths says which. A design's own material can say both, or
derive from a glass and keep the glass's. Said one index instead, it has that at every wavelength.

The glasses are those the single lenses in Thorlabs' and Edmund's catalogs are made of. D-ZK3 and
D-ZLaF52LA are as molded: a molded lens cools too fast for its glass to reach the index in the
glass maker's catalog, and is 0.0027 and 0.0041 below it. The specific heats of S-LAH64, S-TIH53,
D-ZK3 and D-ZLaF52LA, and the conductivities of the last two and of B270, are not published: a
like glass's are given, and the material's note says so. `Sources/Core/OpticalGlass.swift` says
where each figure is from.

### Plastics, with rate and warmth

A plastic is stiffer the faster it is strained and softer the warmer it is, and it turns some of
the energy into heat. The [dynamic studies](dynamics.md#plastics) use that. Each plastic's complex
modulus is a sum of Cole–Cole relaxations, one for each of its transitions:

    E*(ω, T) = E_g (1 − Σ_k w_k / (1 + (iωτ_k(T))^a_k))

Relaxation k takes the share w of the glassy modulus E_g away where the plastic is strained slower
than it relaxes, and loses most where ωτ = 1. Its breadth a, from 0 to 1, spreads it over decades of
frequency. A secondary transition moves with temperature by its activation energy E_a. A glass
transition moves by Williams, Landel and Ferry's universal shift above it (WLF), carried on below
it with the same slope. E_g is set so that the modulus at 1 Hz and 23 °C is the Young's modulus in
the table above.

| Plastic | Transition, where ωτ = 1 at 1 Hz | E_a, kJ/mol | a | w |
|---|---|---|---|---|
| PMMA | β, its side groups turning: 15 °C | 80 | 0.35 | 0.50 |
| | glass: 118 °C | WLF | 0.62 | 0.495 |
| ABS | its rubber's glass: −85 °C | WLF | 0.35 | 0.10 |
| | background: 30 °C | 100 | 0.15 | 0.30 |
| | its SAN's glass: 112 °C | WLF | 0.65 | 0.58 |
| Delrin | γ, its amorphous part's glass: −75 °C | 85 | 0.30 | 0.25 |
| | α, its crystals': 95 °C | 110 | 0.30 | 0.62 |
| Nylon 6/6, dry as molded | γ: −140 °C | 40 | 0.30 | 0.10 |
| | β: −60 °C | 60 | 0.25 | 0.20 |
| | glass: 65 °C | 200 | 0.30 | 0.50 |
| PTFE | γ: −100 °C | 70 | 0.30 | 0.20 |
| | its crystals untwisting: 19 °C | 1000 | 0.30 | 0.25 |
| | its crystals coming apart: 30 °C | 1000 | 0.30 | 0.15 |
| | background: 70 °C | 100 | 0.15 | 0.15 |
| | glass: 125 °C | WLF | 0.40 | 0.20 |
| PEEK | β: −50 °C | 60 | 0.25 | 0.10 |
| | glass: 155 °C | WLF | 0.50 | 0.65 |
| Polyimide | γ: −100 °C | 50 | 0.25 | 0.08 |
| | β: 150 °C | 120 | 0.20 | 0.25 |
| | glass: 380 °C | WLF | 0.50 | 0.55 |

What that comes to, as the stiffness against Young's modulus and the loss factor η:

| Plastic | 20 °C, 1 Hz: E′/E, η | 20 °C, 1 kHz: E′/E, η | 80 °C, 1 kHz: E′/E, η |
|---|---|---|---|
| PMMA | 1.02, 0.097 | 1.35, 0.025 | 1.11, 0.088 |
| ABS | 1.01, 0.023 | 1.10, 0.015 | 1.01, 0.023 |
| Delrin | 1.01, 0.023 | 1.06, 0.010 | 1.00, 0.029 |
| Nylon 6/6, dry | 1.01, 0.021 | 1.11, 0.026 | 0.89, 0.087 |
| PTFE | 1.13, 0.062 | 1.40, 0.029 | 0.67, 0.022 |
| PEEK | 1.00, 0.005 | 1.04, 0.010 | 1.01, 0.007 |
| Polyimide | 1.00, 0.005 | 1.02, 0.005 | 1.00, 0.007 |

The transitions are from McCrum, Read and Williams, *Anelastic and Dielectric Effects in Polymeric
Solids*, with the parameters set to match typical dynamic mechanical analyses of each grade. Away
from a transition the stiffness is good to tens of per cent and the loss to a factor of two; a
transition's temperature is good to some ten degrees. PTFE's crystal transitions are first-order
changes, modeled here as relaxations. Nylon is dry as molded; in moist air, treat it as dry nylon
some 40 °C warmer.

## How it works

A feature holds its material as a value with every figure, and the text holds only the name. One of
the design's own is worked out to the same value from its base and what it changes, so mass, the
canvas, the ray tracer, the [studies](studies.md) and a drawing's title block use either kind alike.
Changing or renaming one updates every solid made of it, in one step of Undo.

Some of the app's materials carry more than single figures: a glass's index from color to color, and
a plastic's stiffness and loss with rate and warmth. A derived material follows its base in these
until it says the figure itself.

A solid made of a material that is neither the app's nor in the document is an error with its line.
It is never taken for something else.

## Design decisions

| Decision | Reason |
|---|---|
| A group is only a name its materials say | There is no list of groups to keep in step, and no empty one to delete |
| A name belongs to the app or to the design, never both, and none differs from another only by case, a space or a hyphen | A document would otherwise change its meaning when the app gains a material |
| A derived material reads through to its base | An anodized aluminum should follow a correction to aluminum |
| A material is said where the body starts | Said on several features, it could disagree with itself |

## How it is checked

The `materials` scenario makes, derives, groups, assigns and deletes materials in the app and checks each
step.

For the plastics, tests hold each to its Young's modulus at 1 Hz and 23 °C, to stiffening with
frequency as its loss requires (Kramers–Kronig, within 10%), to being softer at 80 °C than at 0 °C,
and PMMA to losing most between 110 and 135 °C.

## Limitations

- A design's materials are in that design only.
- A part cannot be given a strength of its own; derive a material for it.
- One figure at room temperature for each property, but for the plastics' stiffness and loss.

## Source files

| File | What is in it |
|---|---|
| `Sources/Core/PartMaterial.swift` | the app's materials, what a material is, and groups |
| `Sources/Core/DocumentMaterial.swift` | a document's own, bases and names |
| `Sources/Core/Structural.swift`, `Thermal.swift` | strengths, Poisson's ratios and emissivities |
| `Sources/App/MaterialsPanel.swift` | the sidebar and the editor |
