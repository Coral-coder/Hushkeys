# Theme textures

Every background texture in Hushkeys is drawn in code when the keyboard needs it. There are no image
files, nothing was downloaded, and nothing is copied or traced from anyone else's artwork. The themes
only suggest a mood through colour and simple shapes: no characters, logos, ride or park names, fonts
or artwork from any film, park or company. All of it is original to this project and shares the
project's license.

| Theme | Texture id | What it looks like | How it's made |
| --- | --- | --- | --- |
| Corsair Deck | `deck` | Worn ship's deck planks with wood grain, knots and nails, a dashed gold route ending in an X, and a faint compass star | Core Graphics in `Shared/ThemeTextures.swift`: rows of planks with random lengths and tones, sine-wave grain lines, ellipse knots, an eight-point star built from triangles, edge vignette |
| Spires at Midnight | `spires` | Deep blue and violet night sky, stars, five firework bursts with drooping sparks, a row of plain towers with pointed roofs and lit windows along the bottom | Core Graphics: gradient sky, seeded random stars, rays of dots around each burst centre, rectangles and triangles for the towers |
| Sunken Lagoon | `lagoon` | Teal water getting darker with depth, soft light dapples near the top, light shafts, bubbles, swaying grass | Core Graphics: three-stop gradient, the Pool Light ripple tile drawn faintly, clipped gradient wedges, stroked circles, quadratic-curve grass blades |
| Gaslight Manor | `manor` | Old purple striped wallpaper with a diamond trellis and small four-petal flowers, two green gas lamp glows, low mist | Core Graphics: stripes, diagonal lines, rotated ellipses, radial gradients |
| Canopy River | `canopy` | Warm green haze, big leaves along the top and sides, hanging vines, ripples on river water | Core Graphics: gradients, a two-curve leaf shape placed at seeded random spots, quadratic vines, short arcs |
| Neon Orbit | `neon` | Dark space with light streaks rushing out from the middle, a tilted cyan orbit ring, a magenta grid floor running to the horizon | Core Graphics: lines with a wide faint copy under a thin bright one, an ellipse, perspective grid lines |
| Pool Light | `caustics` | Moving light ripples on a pool floor; water and light colour and brightness are set in the app | `Shared/Caustics.swift`: two layers of moving Worley-noise cells (second-nearest minus nearest distance, so cell edges are bright and thin) on a sine-warped plane. A 224 pixel tile that repeats seamlessly and a 24-frame loop that joins up with itself (each cell point travels one full circle per loop). Frames hold only the light's strength; the colours are applied when shown |

The random scatter in every texture comes from a fixed seed, so each texture looks the same every time.

The Pool Light pattern was tuned with a short NumPy sketch of the same formula before being written in
Swift; the sketch only rendered test pictures and nothing from it is shipped.
