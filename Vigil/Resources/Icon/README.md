# Vigil app icon

**The Vigil eye.** An eye that keeps watch, with a live pulse line across the iris. It says "monitors your Mac's vitals" at a glance and is deliberately unlike Tidix's teal arc. It's built for the macOS 26/27 layered Liquid Glass icon format: three depth groups, flat source art, and the glass added by the system.

## Files

| File | Use |
|---|---|
| `layers/01-eye.svg` | Back group: white almond eye |
| `layers/02-iris.svg` | Middle group: brand-green iris (#13985f) |
| `layers/03-pulse.svg` | Front group: pulse line and catchlight, the anchor that stays legible in Mono |
| `AppIcon.svg` | Default (light), flattened with the glass look baked in. Source for `AppIcon.icns` |
| `AppIcon-dark.svg` | Dark appearance reference |
| `AppIcon-mono.svg` | Mono reference (Clear and Tinted modes) |

The layers are full 1024 × 1024 canvases with no mask, shadow or highlight, as Icon Composer expects. The flattened files use the classic macOS grid: an 824 pt rounded tile on a 1024 canvas.

## Build the Liquid Glass icon (macOS 26+)

1. In Xcode 26 or later, choose **Xcode › Open Developer Tool › Icon Composer**. Create a document and save it as `Resources/AppIcon.icon`.
2. **Canvas background:** linear gradient, top `#4FE0A0` to bottom `#0A6842`.
3. Drag the three files in `layers/` in. Make each one its own group, in this order from back to front: eye, iris, pulse.
4. **Glass settings:**
   - Eye group: Specular on, Translucency about 20%, Shadow neutral.
   - Iris group: Specular on, Refraction low (about 0.2), so the iris reads like a lens.
   - Pulse group: turn Effects off on the layer so the line stays crisp.
5. **Dark mode:**
   - Background `#1D3328` to `#060E0A`.
   - Eye fill white at 25% opacity.
   - Iris `#2FC27F`.
6. **Mono mode:**
   - Eye fill white at 80%.
   - Iris grey `#5C5C61`.
   - Pulse white.
   - Check Clear and Tinted, both light and dark.
7. Check it at the smallest preview size. The eye and the zigzag should still read at 32 px.

`scripts/bundle.sh` compiles `Resources/AppIcon.icon` with `actool` when it's present. Otherwise it ships `AppIcon.icns` only.

## Build the classic icon (macOS 13–25)

```sh
sh scripts/make-icns.sh   # AppIcon.svg → Resources/AppIcon.icns
```
