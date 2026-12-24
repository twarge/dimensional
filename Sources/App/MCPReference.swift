// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation

extension MCPTools {
    /// What `reference` answers: how a document's text is written, enough
    /// to write one. The full account is docs/Cadmium.md.
    /// Every example here is read and built by Scripts/check-mcp.py.
    static let reference = """
        # Cadmium

        A Dimensional document is text. A package, `Name.dimensional`, is a folder:

            model.cadmium            what is in no part
            Parts/<Part>.cadmium     each part that is in no other, written whole
            Drawings/<Sheet>.cadmium each drawing
            Studies/<Study>.cadmium  each study: thermal, stress, modes, shock, vibration or drop
            values.calcium           the named values, in Calcium (not Cadmium)
            Values/<Part>.calcium    a part's own values: part(values = "Values/<Part>.calcium")
            exports.cadmium          what is exported, and the renders; bom.cadmium the bills of materials
            Materials/<Name>.cadmium each material of the document's own
            Imports/, Decals/        STEP, STL, OBJ and 3MF files and pictures the text names

        Every .cadmium file is read as more of one document: which file a statement is in does not \
        matter, and each statement is read after what it names. `Name.cadmium` alone is the same document \
        as one file. A file begins `@cadmium(version = 1)`; model.cadmium's `@settings(defaultLengthUnit = mm)` \
        says the document's unit, `mm`, `cm`, `m`, `in`, `ft` or `yd`, which every bare length in every \
        file of it is written in. The app saves an `in` document's lengths in inches; changing the unit \
        moves nothing, and writes the same lengths again in the new one. \
        The version goes up whenever the notation gains anything, and the app writes its own into every file \
        it writes. A document with any file in a newer version than the app's is refused whole, read and \
        write alike: update Dimensional rather than editing the version down. The full account, with an \
        example of everything, is docs/Cadmium.md in Dimensional's repository.

        ## Statements

        `name = call(first, label = value, …)`, one a line, some followed by braces holding more. Values: \
        numbers with or without units (`5`, `4cm`, `0.25in`, `30deg`; a bare length is in the document's \
        unit, and any other number in the unit its quantity is said in, as a force in N, a pressure in MPa, \
        a temperature in °C; the unit is written straight after the number, as Calcium writes one, with \
        powers, `*` and `/`, `7.85g/cm^3`, `25W/(m^2*K)`, and Calcium converts any of the same kind, \
        `1kN`, `40psi`, `300K`, and refuses any other; `in` takes no power, `inch^3` does), lists `[0, 0, 5]`, objects `{ diameter = 7, depth = 2 }`, strings `"wood"`, `true`/`false`, \
        names and what is taken from them (`plate.end`, `e0.start`). A name is words with single spaces or \
        hyphens between them, `Wood Base`; one that starts with a digit or with `var`, or has anything else in it, \
        is in backquotes, `` `1/4-20 hole` ``. There are no variables, arithmetic or functions: a number that should follow \
        another is a named value (below). `//` comments are read, and dropped when the app saves. \
        Every argument is labeled, as the signatures here are written, except what a statement works on, \
        written first: the sketch an extrusion sweeps, `extrude(outline, length = 5)`, the features a \
        pattern repeats, what a constraint holds and a dimension's value after it, `distance(e6, 30)`. An \
        argument left unlabeled, one said twice or one a statement does not take is refused, and so is a \
        number out of its range. A word the notation itself defines is bare, in camel case (`boundary = \
        surfaces`, `texture = beadBlasted`, `head = hex`); a name something else defines is in quotes (a \
        material, a standard, a size or a thread class, `scale = "1:2"`, a color). `XY`, `XZ`, `YZ`, `X`, \
        `Y`, `Z` and `ORIGIN` are the origin's, and nothing else is called them. Any feature may also say \
        `hidden = true`, `suppressed = true`, and a sketch `shown = true` (still drawn once something is \
        built from it). A note is a statement of its own, anywhere in the document, a part or a body, and \
        builds nothing: `Stock = note("From 6 mm stock.")`. It belongs to the braces it is in, so one about \
        a feature is written next to it. `caveat("…")` is one that warns, as an import writes after what it \
        could not carry over exactly.

        ## Bodies and parts

            Bracket = body(position = [0, 0, 0]) {
              outline = sketch(on = XY) {
                bottom = line(start = [0, 0], end = [40, 0])
                right = line(start = [40, 0], end = [40, 20])
                top = line(start = [40, 20], end = [0, 20])
                left = line(start = [0, 20], end = [0, 0])
                coincident([bottom.end, right.start])
                coincident([right.end, top.start])
                coincident([top.end, left.start])
                coincident([left.end, bottom.start])
                coincident([bottom.start, ORIGIN])
                horizontal(bottom)
                horizontal(top)
                vertical(left)
                vertical(right)
                horizontalDistance([bottom.start, bottom.end], 40)
                verticalDistance([bottom.start, top.end], 20)
              }
              plate = extrude(outline, length = 5)
              marks = sketch(on = plate.end) {
                c = circle(center = [10, 10], radius = 3)
                diameter(c, 6)
                horizontalDistance([ORIGIN, c.center], 10)
                verticalDistance([ORIGIN, c.center], 10)
              }
              bore = extrudeCut(marks)
              rounded = fillet(radius = 2, edges = [edge(plate.right, plate.top)])
            }

        A body's braces hold what is done to it, in order; each statement works on the body as the one \
        before left it and names no solid. The first statement that makes a solid is the body; with none \
        yet, `Lid = body() { }` or one holding only sketches, it is a body with nothing made in it. A later \
        `extrude`, `revolve`, `sweep`, `loft` or `helix` joins it; `extrudeCut`, `revolveCut`, `sweepCut`, \
        `loftCut` and `helixCut` cut it (a cut goes in and through, unless `length = …`). An extrusion \
        starts at its sketch's plane, or with `start = Solid.face` or `start = aDatumPlane` at that, and \
        `startOffset = 2` that far on from there; `lengthBehind = 3` also runs it that far the \
        other way from there (`extent = toShape` goes up to the body itself, whatever faces are \
        there; `to = Plane`, a datum plane, or `to = { origin = […], normal = […] }` goes up to \
        a plane that is no face; with `direction = [x, y, z]` it runs that way to the face; `to = Solid.face` goes up to \
        that face, and with `offset = 2` to that face moved 2 beneath where it is, into the solid it bounds (out \
        of it with less than nothing). A face \
        that is not flat is gone up to as it is: `extrudeCut(cells, to = blank.face, offset = 4)` cuts pockets whose \
        floors follow a dished face 4 beneath it, every outline of the sketch cut off where it meets the face moved, \
        which each has to lie wholly over), or in its place `toBehind = Solid.face`, `extentBehind = toFirst`, \
        `extentBehind = toLast` (each with `offsetBehind = 1`) or `extentBehind = throughAll` take the \
        second side to that, and in place of a second side `symmetric = true` is half its length each way, or up to a face and \
        as far the other way. A primitive \
        (`box(length = 40, width = 20, height = 5)`, `cylinder(radius = 3, height = 10)`, `sphere(radius = 5)`, \
        `cone(bottomRadius = 5, topRadius = 2, height = 8)`, `torus(majorRadius = 10, minorRadius = 2)`, \
        `wedge(xMin = 0, …, z2Max = 1)`, `ellipsoid(xRadius = 4, yRadius = 6, zRadius = 2)`, and \
        `tetrahedron(edge = 10)`, `octahedron`, `dodecahedron`, `icosahedron`, each by the length of its edge; \
        `position`, `axis` and `angle` place each) can be the first solid, and stands with its middle at its `position`: a box \
        reaches half its length, width and height either side of it, and a cylinder or a cone half its \
        height above and below; after that, and an `importStep` or an `importMesh`, say `union = false` to keep \
        it apart, then `union(it)`, `cut(it)` or `intersect(it)`. `importMesh("Imports/part.stl")` \
        (or `.obj`, `.3mf`) is a file of triangles as a solid of flat faces, `name.f1`, `name.f2`…, \
        triangles in one plane one face; `unit = in` says the file's unit, which is otherwise the \
        document's (a 3MF's own); a mesh that is not closed is refused. A solid apart that takes several \
        statements is a body declared in the braces. `fillet(radius = 2, edges = [edge(a, b), …])`, \
        `chamfer(length = 1, edges = […])` (`secondLength = 2` or `angle = 30deg` for an uneven one), either with \
        `faces = [a face]` for every edge round it, `shell(thickness = 2, faces = [faces taken off])`, \
        `hole(sketch, diameter = 4, depth = 5)` or `extent = throughAll` (drilled at each circle and point of the \
        sketch; `point = 118deg`; with `thread = { size = "M6x1" }`, as deep as the hole unless it says \
        `depth = 9` or `depth = tapped`, DIN 76's runout short, and then `diameter = var 5` last, only what the \
        tap drill comes to; in its place `clearance = { size = "M6x1", fit = fine }` for a screw to pass (or `medium`, which it is unsaid, or `coarse`; ASME's `close`, `normal`, `loose` read too); \
        `counterbore = { diameter = 7, depth = 2 }`, `countersink = { diameter = 8, angle = 90deg }`), \
        `linearPattern([features], instances = 3, spacing = 10, axis = [1, 0, 0])` (`spacings = [5, 20]` for \
        each gap; a second way with `instances2`, `spacing2`, `axis2`; a copy is the feature's own cut or \
        boss moved, not made again where it lands, so pockets that are each to stop at a face are one cut of \
        a sketch that repeats its outline, see Sketches), `circularPattern([features], instances = 6, axis = …, center = […])` (of extrusions, \
        cuts and holes; a whole turn shared out among the copies, or with `angle = 180deg` spread over that with one at each end, as a sketch's `circularPattern`; `axis` is a line, `[0, 0, 1]` through `center`, a datum axis, or what of the model it \
        turns about wherever that goes: a round face `axis = hub.e0`, an edge `axis = edge(a, \
        b)` along it or about its axis, a sketch's line or circle `axis = Sketch.e2`; `reversed = true` turns \
        the other way about it), `mirrorFeatures([features], origin = [0, 0, 0], normal = [1, 0, 0])` or \
        `plane = aDatumPlane`, `mirror(origin = [0, 0, 0], normal = [1, 0, 0])` for the body's mirror image in its \
        place, `draft(angle = 3deg, faces = […], origin = [x, y, z], pull = [0, 0, 1])`, \
        `thread(face = rod.e0, size = "M10x1.5")` on a shaft's side or a \
        bore's wall (the whole face from its open end unless `length`, `offset` or `reversed = true` say \
        otherwise; `class`, `leftHanded = true`, and `modeled = true` to cut it, cosmetic otherwise), \
        `revolve(sketch, axis = Y, angle = 360deg)` (`axis` is `X`, `Y`, a datum axis or `{ origin = […], direction = \
        […] }`), `helix(sketch, axis = Y, pitch = 2, turns = 5)`, `sweep(profile, path = route)`, `loft([bottom, \
        top])`, `thicken(Pad, faces = [Pad.end], thickness = 2)` (a slab of \
        those faces, a solid of its own), `moveFaces(faces = [Pad.end], distance = 2)`, `move(Pad, by = [0, 0, 5])` (a turn first with \
        `axis = Z, angle = 90deg`, about `about = [x, y, z]` or the origin; or `from = [x, y, z], to = [x, y, z]`, the one point put on the other). A part holds bodies, parts, instances and mates: \
        `Fixture = part(position = […]) { … }`; `instance(Bracket, position = […])` shows one again, there in what holds it; with `relative = true` the position is a move from where the part itself stands, and it follows the part. \
        An instance is also a boolean's tool, `cut([Rod, Copy])`: it is then written in that body's braces, before the boolean, with its \
        position in the body's coordinates, where it puts the solid it shows as that was built. So is a pattern of a body, \
        `Row = linearPattern(Pin, …)` in the braces (a name, not a list) and then `cut(Row)`. \
        A pattern written in the part, after a body's braces and naming the body, is a pattern of bodies: \
        `Spokes = circularPattern(Arm, instances = 6, axis = [0, 0, 1])`, and so too \
        `linearPattern(Arm, …)`, `scaledPattern(Arm, instances = 3, factor = 2)` and `mirror(Arm, origin = [0, 0, 0], \
        normal = [1, 0, 0])`. A linear or \
        circular one builds nothing: each copy is the body as it ends up shown again where the pattern puts it, \
        as an instance shows it, a part of its own, not joined to the others, and a bill of materials counts \
        each. A mirror or a scaled one builds the copies, which are not the body moved: its solid is them alone. \
        The body is left as it is, and with the pattern `suppressed = true` the body is all there is. \
        What such a pattern names may also be an instance, a part or another pattern of bodies, and it repeats all \
        that shows: `Row = linearPattern(Ring, instances = 3, spacing = 40, axis = [0, 0, 1])` is the whole ring, the \
        body and its copies, twice more; `linearPattern(Shown, …)` every solid the instance `Shown` shows. A sketch, \
        a datum or anything else with no solid is refused. Where copies are built with, by `cut(Row)` or a mirror, \
        each copy's faces carry the pattern's name for it as well, `face(Row.copy1, Row.pin_side, Ring.copy2)`. In a \
        body's braces a pattern repeats what is in it and joins the copies to it.

        More of what can be done in a body's braces: `offset(distance = 1)` grows the solid all round, \
        `fullRound(faces = [a, middle, b])` rounds the middle face away, `defeature(faces = […])` takes faces off \
        and closes the gap, `surface(faces = […], texture = beadBlasted, ra = 0.8)` says how faces are finished, \
        `datumPlane([Pad.end], offset = 5)`, `datumAxis([edge(a, b)])` and `datumPoint([vertex(a, b, c)])` (from \
        faces, edges, corners, other datums or `XY`, `X`, `ORIGIN`; `angle`, `flipped`, `method = midplane` and \
        the like) are planes, axes and points to build from, `bind(Outline, by = […])` brings another body's \
        sketch or solid here, placed as `move` places, and `importStep("Imports/part.step")` is a STEP file's \
        solid. Sheet metal: `sheet(outline, thickness = 1.5)`, `bend(edge = edge(a, b), angle = 90deg, radius = \
        1, length = 20)` (`lengthTo = outerSharp`, `position = inside`, `miter = [0deg, 10deg]`) and `Flat = \
        unfold(face = Sheet.end, kFactor = 0.44, union = false)`, the sheet laid flat as a solid of its own beside \
        it; a drawing lays it flat with no `unfold` (Drawings). A picture on a face: `decal(face = Pad.end, \
        image = "Decals/logo.png", width = 30)`. Fasteners: `Screws = fasten(Holes, length = 20)` is a screw in \
        every hole of the Hole feature `Holes`, the size its thread or clearance says, a socket head cap screw \
        unless `head = hex` (`button`, `pan`, `countersunk`, …), `drive = torx` or `standard = "DIN912"` says \
        otherwise, with `washer = true`, `lockWasher = true`, `nut = true` where a hole goes through \
        (another washer or nut by its standard, `nut = "ISO7040"`; `nut = { washer = true }` for what is under it) and \
        `modeledThread = true`, written beside the bodies, not in their braces; `fastener("ISO4762", size = \
        "M6", length = 20, position = […])` is one standard part on its own.

        ## Names

        A name is its braces' own, a body's, a part's or a study's: two bodies may each have an `outline` \
        and a `plate`. What is in a part is written in the part's braces, and says no `in`. In the braces it \
        is written in, and in any inside those, a thing goes by its name alone. From anywhere else it is \
        named through what holds it: `Bracket.plate` from outside the body, a face of it \
        `Bracket.plate.end`, and in a part `Fixture.Bracket.plate`. The app writes names so, and `check` \
        and `inspect` give them so. What the app makes it names for what it is, numbered from 2 in its \
        body: `Extrude`, then `Extrude 2`. A name is found nowhere but in its braces and those \
        inside them: said by itself from outside it is refused, though nothing else in the document is \
        called that, and the refusal says how it is named from there. A thing has one name, shown and written, and \
        two in the same braces are refused if they share one. Where something nearer has the name, a `^` \
        before the path starts one level further out, `^^` two: in a body with a `Base` of its own, \
        `^Base.plate.end` is a face of the body `Base` beside it. The braces of bodies, parts and studies \
        are the levels, and a sketch's are not. A full stop before the whole path says it from the document: \
        in a part with an `Arm` of its own, `.Arm.plate.end` is a face of the document's. Use `^` for what \
        is in the same part, so that a copy of the part's text means the copy.

        ## Materials

        `Bracket = body(material = "aluminum") { … }` says what the body is made of, which gives it \
        its look, its mass (`mass of Bracket`) and what a study solves with. A body says the rest of how \
        it looks the same way, once for all of it: `color = "#c0c4cc"`, `opacity` (0 to 1), and for a heat \
        study `emissivity` (0 to 1) and `film` (W/(m²·K)). A solid in no braces says them itself; on \
        a feature in a body's braces they are refused. The app's own: delrin, \
        black delrin, PEEK, aluminum, polyimide, alumina, glass, fused silica, N-SF11, PMMA, quartz, \
        silicon, copper, brass, nylon, ABS, PTFE, steel, stainless steel, cast iron, wood; and for lenses \
        borosilicate, B270, N-BaK4, N-BaF10, N-LaK22, N-F2, N-SF5, N-SF6, N-SF10, N-SF57, S-LAH64, \
        S-TIH53, D-ZK3, D-ZLaF52LA, calcium fluoride, magnesium fluoride, barium fluoride, \
        zinc selenide, germanium, sapphire. A document \
        may have others of its own, each a statement in a file of its own, `Materials/<Name>.cadmium`, \
        named in quotes as a solid names it:

            material("Black Anodized", base = "aluminum", color = "#1c1c1e", emissivity = 0.85)

        With a `base`, one of the app's or another of the document's, it says only what it changes and \
        has the rest from the base as the base now is. Without one it is complete in itself and must say \
        `group` (the group it is listed in: "Metals", "Plastics", "Glass", "Ceramics & Crystals", "Other" or any other name), \
        `density` (kg/m³), `youngsModulus` (GPa), `poissonsRatio`, `yieldStrength` (MPa), \
        `thermalConductivity` (W/(m·K)), `thermalExpansion` (µm/(m·K)), `specificHeat` (J/(kg·K)) and \
        `electricalResistivity` (Ω·m). Either may say `group`, `grade = "…"`, `color`, `metal = true`, `brittle = \
        true`, `roughness` and `opacity` (0 to 1), `lossFactor`, `emissivity` (0 to 1), \
        `relativePermeability`, `relativePermittivity`, `refractiveIndex` (0 for none), `sellmeier = \
        [[B, C], …]` (C in µm²: its index at each wavelength), `transmits = [from, to]` (nm) and `note = "…"`; \
        each figure is a plain number in its unit, or in another of its kind (`200GPa`, `7.85g/cm^3`). A name is not one of the app's, nor another way of writing one \
        (`aluminium`), and a solid made of a material that is in neither list does not read.

        ## Sketches

        `sketch(on = XY)`, `XZ`, `YZ`, `offsetPlane(XY, offset = 5)`, a flat face (`plate.end`, \
        `offsetPlane(plate.end, offset = 2)`, or `facePlane(plate.end, position = […], axis = […], angle = …)` \
        somewhere of its own in the face's frame), a datum plane, or `{ origin = […], xAxis = […], yAxis = […] }`; \
        `flipped = true` after it puts the sketch on the other side, as FreeCAD's Flip Sides \
        (MapReversed): turned over about its Y, so its normal and X run the other way, an offset is out \
        from the other side, and a pad from it goes the other way. Pieces: \
        `line(start = [0, 0], end = [40, 0])`, `circle(center = [10, 10], radius = 3)`, `arc(center = [0, 0], \
        start = [5, 0], end = [0, 5])` (counterclockwise from start to end), `point(at = [5, 5])`, \
        `polygon(sides = 6, center = [0, 0], radius = 10)` and `rectangle(center = [0, 0], width = 40, height = 20)` \
        (below), `spline(through = [[x, y], …])` (`closed = true`), `bspline(poles = [[x, y], …])` (a cubic \
        B-spline on its poles, from the first to the last; `degree`, `weights`, `knots` with `multiplicities`, \
        `periodic = true`), `ellipse(center = [0, 0], majorRadius = 8, minorRadius = 5, rotation = 30deg)`; \
        `construction = true` leaves a piece out of the profile, and `projects = edge(a, b)` or `vertex(…)` makes \
        it construction that follows that edge or corner of the model. The app writes each coordinate \
        `[var 40, var 0]` and a circle's `radius = var 3`: `var` marks a number the solver moves, and may be \
        left out. Every piece has a name, letters, digits and `_` (not `start`, `end` or \
        `bound`), which is what the faces swept from it are named after and is kept as written: \
        `rim = circle(…)` sweeps `Pad.rim` wherever it stands among the others. What the app draws it \
        calls `e` and a number, `e5`, and never one a deleted piece had while anything still refers to it. Positions need only be rough: each sketch is solved as it is read, and \
        its constraints put the pieces where they belong. Constraints, a dimension's value after what it \
        holds: `coincident([a.end, b.start])` (a point on a curve too), `horizontal(e)`, `vertical(e)`, \
        `parallel([a, b])`, `perpendicular([a, b])`, `tangent([a, b])`, `equalLength([a, b])`, `equalRadius([c, d])`, `symmetric([p, q], \
        about = line)`, `fixed(p)`, `distance(e, 40)` or `distance([p, q], 40)`, `horizontalDistance([p, q], \
        40)`, `verticalDistance`, `angle([a, b], 30deg)`, `radius(c, 3)`, `diameter(c, 6)`, and \
        `distance([p, axis], 50, centerline = true)`, from a point across a construction line or `X` or \
        `Y` to its mirror on the far side, which is how the profile of a revolve is sized. A dimension \
        with `reference = true` measures and does not drive, for a size the others already hold: a \
        drawing gives it in brackets where the finished part has an edge at each of its ends. `ORIGIN`, `X` \
        and `Y` are the sketch's own. A piece's points are `.start`, `.end`, `.center`; a bspline's poles \
        are `.pole1` and the legs between them lines, `.leg0` from pole 0 to pole 1, counted from 0, so \
        `perpendicular([e3.leg0, e1])` sets its tangent at its start. A constraint may say `name = "…"`, and \
        a dimension `labelOffset = [x, y]`, where its value is drawn. What the app has no word for it writes as \
        `constraint("Type", …)`, a piece's point it cannot name as `element(3, 1)`, and a piece it cannot \
        draw as `other()`: keep them as they are. `check` says what each sketch has left free.

        A curve by its equation is an open `spline(through = […])` held to one: \
        `equation(rim, "y = a*x^2 + c", a = 0.0125, c = 0)`. The forms are `y = f(x)`, `x = f(y)`, one in both \
        (`x^2/a^2 + y^2/b^2 = 1`) and one in `t`, `equation(e3, "x = r*cos(t), y = r*sin(t)", r = 10, t = [0, 1.570796])`. \
        A parameter written plainly is held, and follows a named value as any number does, `a = var 0.0125 <= 1 / (4 focal length)`; \
        written `a = var 0.25` or left out it is worked out from where the curve's ends are put. The spline's \
        points need only be rough and in order: its ends are placed by constraints and the rest lie on the \
        curve. It is laid out as a B-spline within a millionth of its length, so a face swept from it is a \
        spline's; a conic that has to be exact is a `bspline` of `degree = 2` on three poles (a parabola with \
        no `weights`).

        A regular polygon is one statement, `hex = polygon(sides = 6, center = [0, 0], radius = 10)`: its \
        sides, joined and equal, their corners on a construction circle of that radius, the first corner \
        along the X from the center or `angle = 30deg` round from there, the rest counterclockwise. Its name \
        is the circle's, so `hex.center` is its middle and `radius(hex, 10)` its size to the corners; its sides \
        are `hex.side0`, `hex.side1`, … counted from 0, with their ends (`hex.side0.start`), and `hex.corner2` \
        is where side 2 starts. Its numbers are as rough as any piece's. What is left to hold is where it is, \
        how big and how it is turned: `coincident([hex.center, ORIGIN])`, `horizontal(hex.side1)`, and \
        `distance([hex.center, hex.side1], 22, centerline = true)` for 22 across its flats. A pattern takes \
        its name for all its sides, `linearPattern([hex], …)` and `within = [hex]`. Its pieces are named after \
        it, its sides `hex_side0`, `hex_side1`, … and its circle `hex`, and the faces swept from its sides are \
        `Pad.hex_side0` and so on.

        A rectangle is one statement too, `rect = rectangle(center = [0, 0], width = 40, height = 20)`, and \
        `radius = 3` rounds its corners: its sides `rect_side0` (the bottom) to `rect_side3` counterclockwise, \
        the bottom and top horizontal, `rect_corner0` (bottom left) to `rect_corner3` the arcs at its corners \
        when rounded, tangent and of one radius, and `rect_center` a construction point in its middle; each \
        reads as `rect.side0`, `rect.corner0`, `rect.center` too, and a sharp one's `rect.corner2` is where \
        side 2 starts. Its numbers are as rough as any: hold it with `coincident([rect_center, ORIGIN])`, \
        `distance(rect_side0, 40)` and `distance(rect_side1, 20)` when sharp, \
        `horizontalDistance([rect_corner0.center, rect_corner1.center], 34)` and `radius(rect_corner0, 3)` \
        when rounded. The app writes a polygon or a rectangle back as its one statement until an edit \
        breaks it (deleting, trimming, filleting or chamfering one of its pieces, making one side \
        construction, or taking off a constraint that holds it), and as its pieces from then on, each under \
        the name it had, so nothing that names a piece or a face of it changes.

        A sketch repeats its own pieces: `m0 = mirror(all, axis = e4)` (or `[e0, e1]` for some of them; `X`, `Y` \
        or a line), `p0 = linearPattern([e3], instances = [3, 2], spacing = [20, 15], angle = [0deg, 90deg])` (a count, \
        a spacing and a direction each way, one of each for a single row) and \
        `p1 = circularPattern([e3], instances = 6, center = ORIGIN, angle = 360deg)`; `skip = [[1, 1]]` leaves copies out. \
        A linear pattern fills an outline with `within` in place of `instances`: \
        `p0 = linearPattern([e0, e1, e2, e3, e4, e5], within = [rim], spacing = var 25 <= pitch, angle = [90deg, 30deg], \
        margin = var 3 <= edge)` makes every copy that lies wholly inside `rim` (a circle, or the lines and arcs \
        that close an outline, construction or not) and no nearer its edge than `margin`, stepping both ways \
        from the pieces it names; none is cut by the outline. One spacing is both directions', and two \
        directions 60° apart make a honeycomb. The copies follow the outline, the spacing and the margin as \
        those change. Write only the pattern: the copies are pieces the app makes and writes after it \
        (`copy = [p0, e3, 2, 1]`, construction where what it copies is, and saying nothing of it), and one \
        deleted from the text is skipped from then on. With a cut up to a \
        face that is one statement for every pocket of a lightened plate, here a dish with hexagonal pockets \
        left 3 short of its hollow:

            Dish = body() {
              profile = sketch(on = XZ) {
                axis = line(start = [0, 0], end = [0, 12])
                face = bspline(poles = [[0, 12], [30, 12], [60, 16]], degree = 2)
                edge = line(start = [60, 16], end = [60, 0])
                back = line(start = [60, 0], end = [0, 0])
                coincident([axis.start, ORIGIN])
                coincident([axis.end, face.pole0])
                coincident([face.pole2, edge.start])
                coincident([edge.end, back.start])
                coincident([back.end, axis.start])
                vertical(axis)
                vertical(edge)
                horizontal(back)
                horizontal(face.leg0)
                distance(axis, 12)
                horizontalDistance([face.pole0, face.pole1], 30)
                horizontalDistance([face.pole0, face.pole2], 60)
                verticalDistance([face.pole0, face.pole2], 4)
              }
              blank = revolve(profile, axis = Y, angle = 360deg)
              cells = sketch(on = XY) {
                cell = polygon(sides = 6, center = [0, 0], radius = 6)
                rim = circle(center = [0, 0], radius = 60, construction = true)
                fill = linearPattern([cell], within = [rim], spacing = 14, angle = [90deg, 30deg], margin = 4)
                coincident([cell.center, ORIGIN])
                horizontal(cell.side1)
                distance([cell.center, cell.side1], 11, centerline = true)
                coincident([rim.center, ORIGIN])
                radius(rim, 60)
              }
              pockets = extrudeCut(cells, to = blank.face, offset = 3)
            }

        ## Names of faces

        Each face carries the name the feature that made it gave it, so a reference survives an edit \
        upstream. An extrusion's sides are named after the sketch pieces they were swept from, by \
        the pieces' names: above, `right` sweeps `plate.right` and `top` `plate.top`, and the circle \
        `c` the hole's wall `bore.c`; its ends are `plate.start` and `plate.end`. A fillet names its \
        rounds after the faces they join, `rounded.round_plate_right_plate_top`. A profile feature \
        that sweeps only some closed regions of its sketch lists them, each by the curves round its \
        outside: `extrude(outline, length = 5, regions = [[bottom, left, top, divider]])`, with \
        `right(divider)` for one a region lies on the right of, going the way it runs (a line from its \
        start to its end, a circle counterclockwise); a loop inside a region is a hole in it, and is \
        not listed. A face later features \
        changed may carry several names, written \
        `face(Pad.e3, Shell.inner)`, with `original = true`, `beside = […]` or `near = [x, y, z]` where \
        that is still more than one. An edge is the two faces it is between, \
        `edge(a, b)`, or with `exact = false` wherever their surfaces meet, though the faces themselves do \
        not (an edge a later feature took one of them away from); a corner the faces that meet at it, \
        `vertex(a, b, c)`. A box's faces are `start`, `end` (below and above), `u_min`, `u_max` (along X) \
        and `v_min`, `v_max` (along Y); a `hole`'s are the sides of its half section from the mouth down, so \
        a plain hole's wall is `Bore.e1` (with a counterbore, `e1` and `e2` are the counterbore's wall and \
        floor and `e3` the hole's wall); a shell's walls inside are `inner`. Use \
        `inspect` for the exact text of any of them, as it is said in the solid's own braces. A name is \
        not given again while the document is open: delete `Pocket` and the next is `Pocket 2`.

        ## Named values

        values.calcium holds them, a line each, in Calcium:

            wall = 3 mm
            hole diameter = 5 mm + 2 * 0.1 mm

        A number follows one by saying so where it is written, `var NUMBER <= FORMULA`, \
        where `<=` is an arrow from the formula to the number, Calcium's `=>` the other way round, and not a comparison: \
        `extrude(outline, length = var 3 <= wall)`, `position = [var 20 <= width / 2, 0, 0]`, and a sketch \
        dimension `diameter(c, var 5.2 <= hole diameter)`. The formula is Calcium and runs to the end of \
        its argument; one with a comma outside brackets is written in quotes. The number is what it last \
        came to, worked out again when the value changes: write your best figure, and `check` gives what \
        it comes to. A bare number in Calcium is in millimeters whatever the document's unit, so \
        `var 1.5 <= 2 in - 0.5 in` in an inch document, and `(3/4) in` for a calculation in inches: a \
        formula and a value line are kept as written, and never converted. Only a feature's own numbers and a dimension's value take one, not what a sketch draws. `volume of Bracket` and `mass of Bracket` are values too, \
        read in the values and between braces on a drawing; a set of screws goes by its `fasten`'s name, \
        `mass of Screws`, for all of them, and `Screws 2` is `Screws2`.

        What a size may be out by is written after it, on the same numbers: `length = 5 ± 0.05`, \
        `diameter(c, 8 ±[+0.02, -0.01])` for more one way than the other, and before what it follows, \
        `var 5 ± 0.05 <= wall`. `+/-` reads as `±`. It changes nothing built; a drawing writes it after the size. \
        A value may say what it may be out by too, as Calcium writes it, `wall = 5 ± 0.1 mm` or \
        `bore = 6 ±[+0.012, -0.0] mm`: every size that follows it is then out by what its formula comes to, \
        `var 10 <= 2 wall` by 0.2, on the sketch and on a drawing, with nothing written after the size. \
        One written there is the size's own and is used instead.

        A part or a body may have values of its own, `values { … }` first in its braces, lines of Calcium \
        set in two spaces: what is in it sees them before its part's and the document's, and a name \
        defined again there is that one in it. A part's may instead be a file of the package, \
        `Fixture = part(values = "Values/Fixture.calcium") { … }`, which is where the app keeps them. An \
        instance may change what it shows, `instance(Bracket, overrides = { wall = "4 mm" })`.

        ## Drawings

        A drawing is a statement in a file of its own, `Drawings/<Sheet>.cadmium`: \
        `Sheet = drawing(of = [Widget Assembly, Bracket]) { front = view(front) … }`. `of` names \
        what it draws: a body by its name, as it ends up, or a part, which stands for everything in it, \
        what is added to it later too. With `of` left out it draws everything in the document, whatever \
        is added later; `of = []` draws nothing. It says only what it changes: the sheet (`size = A2`), \
        `scale = "1:2"`, `title`, views' places (`at`) are worked out otherwise. Its dimensions are in the \
        document's unit unless it says another, `units = in`; where a view is put on \
        the sheet (`at`, `gap`, `labelOffset`, a note's `height`) is in the sheet's millimeters. \
        Of a sheet-metal body (a `sheet` and its `bend`s), `flat = flat(at = [150, 90])` is its flat \
        pattern: the blank laid flat as an `unfold` of it would lay it (no `unfold` needed), a phantom \
        line where each bend goes with "UP 90° R1" on it, and the blank's size and each bend's place \
        dimensioned. It may say `kFactor = 0.4` (else the document's `unfold`'s, or 0.5), `face = \
        Base.start` (the face kept and looked at; else the `unfold`'s, or the sheet's `end`), \
        `bends = table` (numbers and a table) or `lines`, `tangents = true`, and a body first where the \
        drawing is of several. A dimension to a bend is `bend(1)`, numbered in the order they are made. \
        A drawing's other arguments, each left out where it is what the drawing has anyway: `size` (`A4` to \
        `A0`, or ANSI `A` to `E`; `portrait = true`), `projection = first` or `third` (the angle; ISO sheets \
        are first, ANSI third), `orientation = [[0, 1, 0], [0, 0, 1]]` (the model's directions Front shows to \
        the right and up), `hiddenLines = false`, `shaded = true`, `decals = true`, `dimensions = none` (with \
        none of its own it dimensions itself), `lengths = chain` or `ordinate`, `valueNames = under` or `only`, \
        `dimensionsFrom = shapes`, `decimals = 2`, `ordinates = true`, `ordinatesFrom = corner`, a break's \
        `gap = 6` and `marks = false`, and the title block's `author`, `number`, `revision`, `date`, \
        `tolerance` and `material`, each in quotes. In its braces: `front = view(front, at = [150, 160], \
        scale = "1:4")` (`front`, `top`, `right`, `rear`, `bottom`, `left`, or a picture, `isometric`, \
        `dimetric`, `trimetric`, which shows hidden lines only with `hiddenLines = true`), `A = section(front, \
        plane = YZ, offset = 12.5)`, `B = detail(front, center = [40, 0, 18], radius = 6)`, `break(along = X, \
        from = 15, to = 25, on = [front, top])`, `note("Break all sharp edges", at = [20, 30])`, and `width = \
        dimension(horizontal, on = front, between = [left, right])` (`distance`, `horizontal`, `vertical`, \
        `radius`, `diameter`, `angle`, `hole`; between edges `edge(a, b)`, the view's sides `left`, `right`, \
        `bottom`, `top`, corners `vertex(…)`, `bend(n)`, `ORIGIN` or places `[x, y, z]`; \
        `class = "H7"`, `count = 4`, `reference = true`, `labelOffset = [x, y]`). A dimension takes no \
        tolerance: it shows the one the model has after the size it measures, `length = 60 ± 0.1`.

        ## Studies

        A study is a statement with what it is solved with in its braces, which the app keeps in \
        `Studies/<Study>.cadmium`. Heat: `Study = thermal(medium = "air", ambient = 25, boundary = \
        surfaces, film = 8, resolution = 160) { Heat = heat(Heater, temperature = 150) }`, or `power = 2` (W), \
        on a body, or on some of its faces with `faces = […]`. Stress: `Study = stress(resolution = \
        96) { … }` holding `Fixture = fixture(Bracket, faces = [Bolt1.side])` and `Load = load(Bracket, \
        faces = [Arm.end], force = [-200, 0, 0])` (N). `modes(…)`, `shock(…)`, `vibration(…)` and \
        `drop(…)` study how the parts move, and hold their fixtures the same way: `modes(modeCount = 10)`, \
        `shock(peak = 50, duration = 11, pulse = halfSine)` (g, ms), `vibration(psd = [[20, 0.01], [2000, \
        0.01]])` (Hz, g²/Hz) and `drop(height = 1000)`. A fixture may say `kind = roller` to let the face slide \
        in its own plane; a load `pressure = 0.5` (MPa); `contact(Lid, Box, kind = frictionless)` is how two \
        touching parts hold each other where not `bonded` (`noTension`). A thermal study's `ambient` is °C and \
        its `film` W/(m²·K), with `contactResistance` (m²·K/W) where parts touch and `slice = XY, offset = 3`. \
        A study keeps the view its results are shown from, as a render keeps its camera (`azimuth`, \
        `elevation`, `zoom`, …, and `section = { normal = [0, 1, 0], offset = 12.5 }`). A fixture, a load or \
        heat outside a study's braces is refused; its name is its study's own, so each study may have a \
        `Fixture`. \
        What heat, a fixture or a load is on is a list, each body by its name: a body alone is all of \
        it, and `faces = […]` after a body are those faces of it, named as in its own braces (as \
        `inspect` gives them), as `fixture(Bracket, faces = [Bolt1.side], Foot)` holds one face of the \
        bracket and the whole foot. A study is of every \
        body unless it says which with `of = [Bracket, Foot]` first: the rest are then left out of it. \
        Materials come from the bodies. `check` lists the studies but does not solve them: `solve` does, \
        which can take minutes, and `studies` reads what each found.

        ## Renders, exports and bills of materials

        Outside every part, the app keeps these in `exports.cadmium` and `bom.cadmium`. `Hero = \
        render(azimuth = 45deg, elevation = 35deg, size = [2048, 2048])` is a picture of the model from a \
        camera (`roll`, `zoom`, `target` and `fitRadius` in the document's unit, `orthographic = true`, \
        `fieldOfView = 30deg`, `style = \
        visualized`, `rayTraced = true`, `dark = true`); `export(step)`, `export(fcstd)`, `export(threemf)`, \
        `export(Hero)`, `export(Sheet)` (a PDF, or `format = svg`, `dxf`, `png`, `jpeg`) and `export(Parts)` say \
        what is exported, and `updateExports(onChange = true)` or `onClose = true` when. `Parts = bom(of = \
        Fixture, categories = [made, purchased, hardware], build = 10)` is a bill of materials \
        (`includeHidden = false` to leave hidden bodies out), and `item(Fixture.Bracket, partNumber = \
        "TL-1001", vendor = "…", cost = 12.5)` what is said of one item in it.

        ## Working with it

        After each change `check` the document: it says the line of anything that does not read, what \
        did not build and why. Then `inspect` a solid before naming its faces, and `render` to look: `view` is \
        a standard one and `from = [1, -1, -0.6]` any other, here from the front right and below; the model \
        fills the picture, `zoom = 3` with `at = [x, y, z]` looks closely at one place, `parallel = true` \
        takes the perspective out, and `section = "x"` (with `sectionAt`, `sectionFlipped`) cuts it open to \
        show a wall or a pocket's floor. `sketch = "Plate.Outline"` draws that one sketch instead, as its \
        editor shows it: its pieces, green where nothing is left free, its dimensions and its \
        constraints' marks (`model = true` for the model behind it). The \
        app writes the text again in its own form when it saves: comments dropped, defaults left out, a \
        polygon as its lines. Read again before editing what it may have saved.

        A thing a mate holds (`mateTouching`, `mateCoaxial`, …, which the app writes at the end of a \
        part) is built where its mates put it, and its `position` is only where it starts from: rough \
        is enough. `check`, `inspect` and `render` have it where the mates put it, and `check` says \
        where that is, under `mates`, when it is not where the text has it. The text is left as written; \
        the app writes the place in when it saves.

        A mate holds the first thing it names to the second, in a part's braces after what it names: \
        `Hinge = mateCoaxial([Pin.Extrude.e0, Leaf.Hole.e1], flipped = true)`. The kinds: `mateTouching` \
        (two flat faces face to face, `gap = 1`), `mateFlush` (level, facing the same way, `offset = 1`), \
        `mateCoaxial` (two axes in line: round faces, round edges or straight edges), `mateInserted` (two \
        round edges in line and their planes together, `gap`), `mateTangent` (a round face or edge against \
        a flat one), `matePoint` (a corner or a round edge's center on a point, an axis or a plane), \
        `mateParallel` (two directions), `mateDistance([a, b], distance = 5)` (faces, axes or points so \
        far apart), `mateAngle([a, b], angle = 30deg)` (two faces, or two edges or axes), \
        `mateWidth([[Tab.left, Tab.right], [Slot.left, Slot.right]])` (centered between two faces, \
        `offset` off the middle; one round face may stand for the first pair), `mateSymmetric([a, b], \
        about = Frame.middle)` (mirror images in a flat face or a plane such as `YZ`), and \
        `mateLocked([Lid, Base], position = [80, 0, 0])` (two things as one: where the first stands in the \
        second's coordinates, with `axis` and `angle` if it is turned). `flipped = true` turns one the \
        other way round or puts it on the other side. Each end is a face, `edge(a, b)`, `vertex(…)`, a \
        datum, `XY` … `Z` or `ORIGIN`, a thing's own origin plane or axis, `origin(Lid, XZ)` (a part, or \
        a body by its first feature, `origin(Lid.Extrude, XZ)`), or what an instance shows, \
        `through(Copy, Base.end)`. `Anchored = anchored(Base)` keeps one thing where it stands, and what \
        is mated to it goes to it.
        """
}
