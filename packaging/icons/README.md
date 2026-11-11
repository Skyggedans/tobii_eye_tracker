# Tobii Hub icon

`tobii-hub.svg` is the master. The PNG set (16, 24, 32, 48, 64, 128, 256,
512, 1024) and `tobii-hub.ico` are generated from it by `./build.sh`, which
needs ImageMagick 7 (`magick`). Regenerate rather than editing a raster.

## Provenance

The mark reproduces the official Tobii eye mark as it appears in Tobii's
32×32 application icon, scaled to 512×512 and reconstructed geometrically:

- blue disc `#00BEFF`, radius 248 (8 px margin in the 512 viewBox);
- white ring, centred, outer radius 148.8 (≈ 0.6 R), stroke width 32.55 so
  the inner radius is ≈ 116.25 (≈ 0.469 R);
- white dot, radius 46.5 (≈ 0.1875 R), centre at (305.6, 180.05) — ≈ 0.359 R
  from the middle at 310°.

## Trademark position

"Tobii" and the eye mark are trademarks of Tobii AB. The mark is used here
to identify the application's interoperability with Tobii devices; it does
not imply affiliation with or endorsement by Tobii AB. The repository's MIT
licence covers the code, not the mark.
