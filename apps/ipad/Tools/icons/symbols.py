"""Writes the drawings as symbols in the asset catalog, and their names as Swift.

Run it through `Tools/icons/build`, which compiles the outliner it needs.
"""
import json, pathlib, shutil, subprocess, sys
from drawings import I, CLOSE_FIT
from geo import parse, show, tf

outliner, root = sys.argv[1], pathlib.Path(sys.argv[2])
CATALOG = root / 'Modules/TNModel/Icons.xcassets'
SWIFT = root / 'Modules/TNModel/Icon.swift'

# The line's weight on the 24 grid for each text weight the app sets icons in.
WEIGHTS = {'Regular': 1.5, 'Medium': 1.7, 'Semibold': 1.95}
# A symbol template is 100 points to the em. One grid step is a point at the
# bar's 17-point size, for the medium scale, and a little over: 1.08.
SCALES = {'S': (.783, 696), 'M': (1, 1126), 'L': (1.29, 1556)}
CAP = 70.459
STEP = 100 / 17 * 1.08

def bounds(marks):
    xs = [x for _, d in marks for _, q in parse(d) for x, _ in q]
    return min(xs), max(xs)

jobs, wanted = [], []
for name, marks in I.items():
    for weight, w in WEIGHTS.items():
        for layer in ('tint', 'line'):
            part = [(w * k if kind == 'line' else 0, show(parse(d))) for kind, d, k in marks if (kind == 'tint') == (layer == 'tint')]
            if part:
                jobs.append((name, weight, layer))
                wanted.append('|'.join(f'{a:.3f}\t{d}' for a, d in part))
shapes = subprocess.run([outliner], input='\n'.join(wanted) + '\n', capture_output=True, text=True, check=True).stdout.splitlines()
assert len(shapes) == len(jobs)
shape = dict(zip(jobs, shapes))

def symbol(name):
    guides = ''.join(f'<line id="Baseline-{s}" x1="263" x2="3036" y1="{y}" y2="{y}" style="fill:none;stroke:#27AAE1;stroke-width:0.5"/><line id="Capline-{s}" x1="263" x2="3036" y1="{y-CAP}" y2="{y-CAP}" style="fill:none;stroke:#27AAE1;stroke-width:0.5"/>' for s, (_, y) in SCALES.items())
    drawn = ''
    has_tint = (name, 'Regular', 'tint') in shape
    for column, weight in enumerate(WEIGHTS):
        left, right = 2, 22
        if name in CLOSE_FIT:
            low, high = bounds([(0, shape[name, weight, 'line'])])
            left, right = low - .8, high + .8
        for s, (k, y) in SCALES.items():
            k *= STEP
            x = 600 + 700 * column
            guides += ''.join(f'<line id="{side}-margin-{weight}-{s}" x1="{at:.3f}" x2="{at:.3f}" y1="{y-95}" y2="{y+25}" style="fill:none;stroke:#00AEEF;stroke-width:0.5"/>' for side, at in (('left', x), ('right', x + (right - left) * k)))
            move = (k, 0, 0, k, -left * k, -CAP / 2 - 12 * k)
            paths = ''
            if has_tint: paths += f'<path class="monochrome-0 multicolor-0:tintColor hierarchical-0:tertiary SFSymbolsPreview0000004D" d="{tf(shape[name, weight, "tint"], move)}"/>'
            n = int(has_tint)
            paths += f'<path class="monochrome-{n} multicolor-{n}:tintColor hierarchical-{n}:primary SFSymbolsPreview000000" d="{tf(shape[name, weight, "line"], move)}"/>'
            drawn += f'<g id="{weight}-{s}" transform="matrix(1 0 0 1 {x} {y})">{paths}</g>'
    style = '.monochrome-0{fill:#000000}.monochrome-1{fill:#000000}.multicolor-0\\:tintColor{fill:#007AFF}.multicolor-1\\:tintColor{fill:#007AFF}.hierarchical-0\\:tertiary{fill:#8E8E8E}.hierarchical-0\\:primary{fill:#212121}.hierarchical-1\\:primary{fill:#212121}.SFSymbolsPreview000000{fill:#000000;opacity:1}.SFSymbolsPreview0000004D{fill:#000000;opacity:.3}'
    return f'<?xml version="1.0" encoding="UTF-8"?>\n<svg version="1.1" xmlns="http://www.w3.org/2000/svg" width="3300" height="2200"><style>{style}</style><g id="Notes"><rect id="artboard" width="3300" height="2200" style="fill:white;opacity:1"/><text id="template-version" style="stroke:none;fill:black;font-family:sans-serif;font-size:13;text-anchor:end" transform="matrix(1 0 0 1 3036 1933)">Template v.3.0</text></g><g id="Guides">{guides}</g><g id="Symbols">{drawn}</g></svg>\n'

if CATALOG.exists(): shutil.rmtree(CATALOG)
CATALOG.mkdir(parents=True)
INFO = {'author': 'xcode', 'version': 1}
def write(path, value): path.write_text(json.dumps(value, indent=2, sort_keys=True) + '\n')
write(CATALOG / 'Contents.json', {'info': INFO})
for name in I:
    folder = CATALOG / f'{name}.symbolset'
    folder.mkdir()
    (folder / f'{name}.svg').write_text(symbol(name))
    write(folder / 'Contents.json', {'info': INFO, 'properties': {'symbol-rendering-intent': 'hierarchical'}, 'symbols': [{'filename': f'{name}.svg', 'idiom': 'universal'}]})

cases = '\n'.join(f'    case {n}' for n in sorted(I, key=str.lower))
SWIFT.write_text(f'''import Foundation

// Written by `Tools/icons/build` from `Tools/icons/drawings.py`. Change an
// icon there; an edit made here is lost.

/// Every icon in the app, by the symbol it is in `Icons.xcassets`. They are
/// TuberNotes' own, so an icon the set lacks is drawn, not borrowed
/// (`Docs/Design/Feel.md`, *Icons*).
package enum Icon: String, CaseIterable, Sendable {{
{cases}

    /// The bundle that holds them.
    package static let bundle = Bundle(for: Token.self)
    private final class Token {{}}
}}
''')
print(f'{len(I)} icons')
