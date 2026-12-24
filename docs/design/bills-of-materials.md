# Bills of materials

The bill of materials (BOM) lists the components in a design and calculates quantities from the model. Each row includes a category and the quantities needed for production. See [Bills of materials](../cadmium/outputs.md#bills-of-materials) for the Cadmium syntax.

## What it does

Choose **New Bill of Materials** to include the entire document. Select the new entry below the drawings in the sidebar. The table replaces the canvas and its settings appear in the Inspector. The rows update automatically as you edit the model.

### What is counted

| Item | Counting rule |
|---|---|
| Body | Count the original, every instance and every pattern copy, including occurrences in repeated parts. |
| Variant | Count an instance with overridden named values as a separate part. |
| Fastener | Group by standard, size and length across all fastener features, for example `M6×20 ISO 4762`. |
| Fastener set | Count the screw, washers and nut once per hole. |
| Imported STEP file or mesh | Count as a body. |

A Boolean operation consumes its tool body, so the BOM excludes it. A body referenced by a binder still counts. Hidden bodies count by default.

The BOM excludes suppressed features, sketches, decals, binders, datums, mates, light sources, detectors, studies and flat patterns.

### Categories

Each item is *Made*, *Purchased* or *Hardware*. The first rule that fits decides:

1. A fastener feature is Hardware.
2. A body whose name reads as hardware is Hardware. It holds a word such as screw, bolt,
   nut, washer, pin, dowel, rivet, standoff, circlip, grommet, o-ring or threaded insert,
   or a designation such as `M3x10`, `ISO 4762`, `DIN 912` or `#4-40`.
3. A STEP import that stands in for nothing, or a mesh import, is Purchased: a vendor's
   model.
4. Anything else is Made.

A new list covers every category. A list of screws and small hardware is a second list
with only Hardware ticked. It stays right as fasteners are added.

### Settings

**Of an item, shared by every list:** its category where the guess is wrong, whether it is
left out of every list, part number, description, vendor, unit cost, currency (USD unless
set) and pack size. A variant has its body's settings until it is given its own.

**Of a list:** the part it covers, the categories, a filter on name, part number and
description, how many are built, flattened or structured, the margin and the categories it
is for, whether costs show, whether copies merge, and whether hidden bodies count.

### Merging

- Items with the same part number are one row, whatever they are called.
- FreeCAD names a copy by adding a three-digit counter to the name, `Bearing006`. Items
  of the same category whose names differ only in that counter are one row. A list can
  turn this off where two such bodies really differ.

## How it works

### Row arithmetic

```
quantity  = occurrences in what the list covers × build quantity
extra     = max(ceil(quantity × percent / 100), minimum)   for the margin's categories, else 0
order     = quantity + extra, rounded up to whole packs
packs     = order / pack size
extended  = order × unit cost
total     = Σ extended, one sum per currency
```

The margin belongs to the list: a production run adds 10 % on screws, and a quote for one
prototype adds none. The pack size belongs to the item, because the screws come in
hundreds whatever the list. Currencies are never converted.

### Flattened and structured

**Flattened** gives one row to an item, summed over everything the list covers, grouped
Made, Purchased, Hardware and then by name.

**Structured** gives the tree of parts. Each part has a row, with how many of it its
parent has, and under it the items and parts directly in it, counted per one of that part.
Quantities for the build multiply down the tree. Rows are numbered `1`, `1.1`, `1.2.3`. A
part costs the sum of what is under it, and shows no cost where that is in more than one
currency. A part with nothing in it that the list takes is not shown.

### What a setting is kept by

An item's settings are kept by a key that does not change when it is renamed or moved: the
name of the body's first feature, which the document never gives to anything else, or a
fastener's standard, size and length. Settings of features that are gone are dropped when
the document is saved.

### CSV

A list is written as CSV with the columns the table shows and a total for each currency.
It needs no geometry, so it is written straight from the document. Text that a spreadsheet
would take for a formula is written with a `'` before it. Export as CSV… in the inspector
writes one file. Export with the Document adds the list to the document's
[exports](import-export.md#exports).

A list's settings are no part of the design, so changing them leaves the STEP and PDF
exports up to date. Its own CSV goes out of date when its text would change.

## Design decisions

| Decision | Reason |
|---|---|
| Rows are counted, never typed | A typed list goes stale as the design changes |
| Categories worked out | A tag set by hand on each part is work, and is forgotten on the next one |
| A setting on the item as the way out | One correction holds in every list |
| No list of what each BOM includes or leaves out | It would go stale as parts are added |
| Items told apart by identity, not by name | A name can be shared or changed |

## How it is checked

`BillOfMaterialsTests` covers counting through instances, parts, binders and variants, the
categories, merging, structured numbering, CSV quoting and the settings' round trip
through a document. Its worked row is three M3×10 ISO 4762 screws an assembly, at 0.12
each, sold in hundreds:

| Build | Margin | Quantity | Extra | Order | Packs | Cost |
|---|---|---|---|---|---|---|
| 10 | 10 %, at least 5 | 30 | 5 | 100 | 1 | 12.00 |
| 10 | 12 %, no minimum | 30 | 4 | | | |

The `bom` scenario pictures the sidebar, the table and the inspector.

## Source files

| File | What is in it |
|---|---|
| `Sources/Core/BillOfMaterials.swift` | items, categories, counting, rows, CSV |
| `Sources/App/BOMView.swift` | the sidebar's section and the table |
| `Sources/App/BOMInspector.swift` | a list's settings and an item's |
| `Sources/App/BOMScenario.swift` | the `bom` scenario |
| `Tests/CoreTests/BillOfMaterialsTests.swift` | the tests |
