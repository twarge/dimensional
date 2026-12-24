# Optics

Place a source and a detector in the model to trace light through an optical system. The detector shows the intensity distribution alongside the first-order optical properties.

See [Optics](../cadmium/features.md#optics) for the Cadmium syntax.

<!-- figure optics-diode-laser | Diode Laser | --size 1400x800 --from 1,-1.5,0.8 --at 34,0,0 --zoom 1.7 --parallel | A laser diode's rays, spreading fast one way and slowly the other, made parallel by one cylinder lens and then the other -->
<img src="figures/optics-diode-laser.avif" alt="A laser diode's rays, spreading fast one way and slowly the other, made parallel by one cylinder lens and then the other">
<!-- /figure -->

*`Examples/Diode Laser.dimensional`: a 105 µm multimode diode made into a beam 12 mm across.*

## What it does

A **light source** emits a cone of rays from a point, a parallel beam or light from a narrow bar like the emitting stripe of a laser diode. A **detector** records rays on a rectangular plane. Neither creates a solid.

Choose **Optical Study** from the sidebar's + menu to add a source and a detector. Click either to open Light, then click Done when you finish editing.

What each part does to light comes from what it is already said to be:

| The part | What light does |
|---|---|
| of a glass or a clear plastic | bends by the material's index at that wavelength, and loses what Fresnel's equations say reflects |
| with a mirror or high-reflection coating, or a polished metal face | turns back |
| anything else | stops |

So a mount that clips the beam shows as rays ending on it, and hiding a part takes it out of the
way. Glass against glass is one surface between the two indices. Light too shallow to leave a glass
stays in it.

The Inspector says how many rays arrived, were stopped or left. For a detector it shows the spot
diagram, a spot for each source: the RMS radius, the furthest ray, the radius holding 80% of the
light, the share of light arriving, where the spot is sharpest, and how it changes through focus.

With the spot is the **intensity**: a smoothed picture of how bright the light is from place to
place, a cut through its middle each way with the Gaussian of the same D4σ dashed beside it, and the
beam's widths at 1/e², at half the maximum and as D4σ. It gives the brightest place in W/mm² for
each watt sent. A slider smooths it less or more. The map is also the small picture under the
detector in the sidebar, and comes first in the Inspector. Settings ▸ General ▸ Optical Studies has
both start with the spot diagram instead. In the sidebar, up to three sources' images stand side by
side; more are one spot diagram.

A source says how many rays it sends and in what **pattern**: regular, in rings or a grid; even,
scattered with neither gaps nor clumps; or random, each by chance, with a seed that chooses which.

A source can have several wavelengths, each traced and drawn in its own color. Blue and Red Too
adds the F and C lines. Fill the First Lens opens a point source's cone just wide enough for the
first lens ahead of it. Follow Focus has the detector move itself to the smallest spot.

## How it works

**Tracing.** The kernel follows each ray against the solids' exact surfaces, not their triangles,
in no set order. It runs off the main thread and is kept until a source, a detector, a solid or a
material changes.

**Lenses.** A round lens is a cylinder met with a sphere for each convex face and cut by one for
each concave face. The spheres are turned so that their poles and seams are off the clear aperture.
A cylinder lens is its section swept along its length. Radii are signed the usual way: positive
with the center of curvature ahead. A radius smaller than half the lens, or faces that meet before
the rim, are refused with the reason. A lens of any other section, such as an acylinder, is a body
drawn from a sketch held to its [equation](../cadmium/sketches.md), as the example's first lens is.

**Bars.** Each axis is given by its full width at half maximum, as datasheets give a far field. The
fast axis is a single mode's Gaussian. A stripe tens of micrometers wide shines in many modes at
once along the slow axis, and their light together is even across the middle and steep at its sides:
a super-Gaussian, exp(−ln 2 · |2θ/width|ᵐ), of order 4 unless the source says otherwise, with order
2 for a single mode. For the same width at half maximum it is narrower at 1/e² than a Gaussian,
10.4° to 13.6° for 8°, so it asks for a longer slow-axis lens. The light is even along each stripe.
A bar can have a row of stripes at a pitch, which share the rays.

**Patterns.** Every ray carries as much light, so the share of rays that arrive is the share of
light. A regular pattern is rings for a point or a beam, and for a bar a grid of equal shares of the
light each way. An even one is a sunflower's spiral for a point or a beam. For a bar its fast angles
step evenly through the light, its slow angles and places along the stripe follow a low-discrepancy
sequence, and each ray is sent with its mirror images across both axes, so its middle is exactly on
the axis. A random one draws from a generator started at its seed, so one document always gives one
spot. The canvas and the spot diagram draw a few thousand rays at most; the figures use them all.

**Intensity.** Each ray's light is spread over a Gaussian whose width each way follows Scott's rule:
the spread of the middle half of the light, less the more rays there are. A line of light is so
smoothed little across it. Each cut is worked out at its own scale and not read off the picture,
whose squares may be coarser than the beam is thin. Widths at half and at 1/e² are read off the
smoothed cuts, and are wider than the beam's by what the smoothing adds, a few parts in a hundred.
D4σ is of the rays themselves. With several sources, each image has a picture of its own.

**Glasses.** A material's Sellmeier equation gives its index, so each wavelength bends by its own.
Germanium and silicon pass no visible light, and rays end at them. A lens has no optical figures
of its own beyond its shape: see [Glass and crystals](materials.md#glass-and-crystals).

**Aspheres.** A lens's face is a sphere, or in a cylinder lens a circle, or the even asphere of data
sheets: a conic constant and terms in h⁴ to h¹⁶. A round lens with one is its section turned about
its axis, and a cylinder lens its section swept. The solid's curve is a spline that has the
equation's own height and slope at the end of each piece and is within a few nanometers between.
That is where a ray meets the lens. It is bent there by the equation's slope, not the spline's.

**Stock lenses.** Swap, in a lens's Inspector, lists Thorlabs' and Edmund's single lenses with their
focal lengths at the source's wavelength, those nearest the lens's own first. A click puts one in:
faces, sizes and glass, on the same axis and the same way round. It can keep its front face where
it was, or either focus, and to begin with it keeps the focus a source is at. Nothing is written of
where the figures came from. A lens whose figures and glass are a stock one's is shown as that.
Edmund's acylinders and Focuslight's collimators are not listed, as neither supplier publishes the
curve.

**First-order figures.** For each source, the lenses that share the axis of the nearest one ahead
are traced paraxially. That gives the focal length, back focus, object and image distances,
magnification, the image distance at each wavelength, and how far the detector stands from the
image. A lens's own Inspector gives its focal length by the thick-lens equation at the source's
wavelength, and its focus shift from red to blue.

**Focus.** The squared RMS radius is a parabola in the detector's shift, so the best focus is found
in closed form. A detector that follows focus goes first to the paraxial image and then to the
smallest spot, tracing again from each new place up to four times, so that a ray carried on in a
straight line cannot pass through something unseen.

## Design decisions

| Decision | Reason |
|---|---|
| Rays meet the exact surfaces | A triangle's flat face bends light the wrong way by its whole facet angle |
| One ray is one path, with no splitting | The spot and the light arriving are what is asked; ghosts would need a ray for each surface pair |
| With several sources, focus is judged by each spot about its own center | Judged about the center of everything, bringing two images together would look like focus |
| Intensity is smoothed by a rule and says by how much | A picture binned by eye shows the bins; the slider shows what is the light's and what is the smoothing's |
| Regular is the pattern a source starts with, and even is offered for intensity | Rings and rows show aberrations plainly in a spot, and show as stripes in a picture of brightness |
| Materials say what a part is to light | A part need not be described twice, and a mount blocks light without being told to |

## How it is checked

**A singlet against first-order optics** (`Tests/Fixtures/Optics.dimensional`): a biconvex N-BK7
lens, radii 51.5 mm, 5.3 mm thick, with a point 100 mm before it.

| | By hand | Dimensional |
|---|---|---|
| Focal length, thick lens | 50.7151 mm | 50.7151 mm |
| Image past the back of the lens | 99.3064 mm | 99.3064 mm |
| Magnification | −0.99318 | −0.99318 |
| Image at 486.1 / 656.3 nm | 97.2137 / 100.2642 mm | 97.2137 / 100.2642 mm |

The traced smallest spot is 3.59 mm short of that image, as spherical aberration at f/3.2 makes it.
With the cone narrowed to 0.5° it is 0.05 mm short.

**The diode laser against another ray tracer.** `Examples/Diode Laser.dimensional` has 1000 rays, an
acylindrical lens, a cylinder lens and a 24 mm detector 100 mm away. A tracer written separately in
Python was given the same rays and the lens maker's surface.

| | Dimensional | The other tracer |
|---|---|---|
| Rays arriving, of 1000 | 992 | 992 |
| Light arriving | 77.6% | 77.6% |
| RMS radius | 4442.47 µm | 4442.47 µm |
| Furthest ray | 9474.17 µm | 9474.17 µm |

The eight that miss are too steep for the first lens. The light is less than the rays by what four
uncoated faces reflect.

**Aspheres.** A beam along the axis into the flat of a lens whose back is a hyperbola with k = −n²
lands within 10 nm of one point. Behind an asphere of four terms, round or a cylinder lens, every ray
leaves as Snell's law and the equation's slope say to 1e-8.

`Tests/CoreTests/LensTests.swift` also holds the catalog's indices and Abbe numbers to the makers',
Snell's law to 1e-12, the lensmaker's equation in every form, each lens's volume and refusals, and
each pattern's spread, with a wide stripe's held to its super-Gaussian and a row's light to its
stripes. A single mode's far field and an even beam must come out of the intensity picture at their
known widths and brightness, with all of the light in it. The `optics` scenario pictures the singlet
with its Inspectors.

## Limitations

- No ghosts, polarization, scatter or glass of varying index, and no diffraction: a spot is never
  smaller than the rays say.
- What a coating does to the light that passes is not followed.
- The intensity is an estimate from rays, with no diffraction or interference: near a sharp focus
  the light is wider and less bright than it says. It needs 20 rays to arrive, and a thousand or
  more to be smooth.
- A square edge comes out rounded by the smoothing, and the images of a row of stripes can run
  together: more rays and less smoothing show them apart.
- Every stripe of a row shines alike, in step with none of the others, and stands exactly in line.
  The modes are not followed one by one, so a far field with two lobes or filaments is not shown.
- First-order figures know lenses only. A mirror or a hand-drawn lens is traced but not in them,
  and they are not given for a source with a cylinder lens on its axis, which has a focus each way.
- Fill the First Lens looks for a round lens, not a cylinder lens or a stop before it.

## Source files

| File | What is in it |
|---|---|
| `Kernel/src/optics.rs` | the tracing |
| `Sources/Core/Optics.swift` | sources, detectors, glasses, spots and first-order optics |
| `Sources/Core/IntensityMap.swift` | the smoothed intensity, its cuts and the beam's widths |
| `Sources/App/OpticsPanel.swift` | the Inspector's figures, spot diagrams and intensity |
| `Tests/CoreTests/LensTests.swift` | the checks above |
