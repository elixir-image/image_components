# TODO

Work for `image_components`. Items 9–14 come from running the library against Mishka CMS at commit `39e115f`; the full list is in `~/Development/localize/mishka-gaps.md`.

## Open

* [ ] **Write the remaining ops in the URL builders** — `Border`, `Rounded`, `Flip`, `Draw`, `DropShadow`, `Sepia`, `Pixelate`, `PixelateFaces`, `Opacity`, `Fade`, `ReplaceColor`, `Colorspace`, `Enhance`, `Segment` and `Posterize`, and ImageKit's `e-contrast` and `e-grayscale`, are read by image_plug and dropped by every builder whose CDN has them. Each needs checking against the live CDN; borders and flips first.

## Done

* [x] **Rotate after resize in the URL builders** — a rotation with `before_resize: false` is a later stage on Cloudinary (`/a_90`) and ImageKit (`:rt-90`), and the turn before a resize to the turned box, gravity turned too, on Cloudflare. 2026-12-11.

* [x] **Cloudinary and imgix `:crop` and `:extract`** — Cloudinary `:crop` is `c_lfill` and `:extract` is `c_crop` (with `{:crop_offset}`), imgix `:crop` and the new `:aspect_crop` are `fit=min`, Cloudflare `:aspect_crop` is `fit=aspect-crop`. 2026-12-11.

* [x] **ImageKit fit modes** — `cm-` crop modes, `c-` strategies with `maintain_ratio` as the cover default, `:outside`/`:extract`, and `{:crop_offset}`/`{:crop_center}` placement. 2026-12-11.

* [x] **Gravity projection round-trips** — every `Ops.Resize.gravity()` value now parses back through the matching image_plug provider; corners on Cloudflare are focal points, `{:xy, x, y}` is carried on Cloudflare and imgix and dropped on Cloudinary and ImageKit, and the live suite checks gravity on the three public CDNs. 2026-12-11, v0.3.1.

* [x] **Image 1.0** — requires `image ~> 1.0` and `image_plug ~> 0.4`. 2026-12-11, v0.3.0.

* [x] **Tighten the truncated-BlurHash test** — the bare `:unexpected_end` was image 0.67.0 only; the `image` floor is now `~> 0.74` and `from_blurhash/2` always returns `%Image.Error{}`. 2026-11-28.

* [x] **Invalid transform values reach the URL** — `build_pipeline/1` validates every attribute against the IR, and `<.iiif>` static mode uses it. 2026-11-28.

* [x] **Inline `style` in `<.iiif>`** — `nonce` on `<.iiif>` puts the `:tiles` and `:viewer` CSS in a `<style nonce>` element; viewer sizes are validated. 2026-11-28.

* [x] **`<.iiif>` raises on its render path** — `:tiles` falls back to `:static`, an unknown `mode` renders as `:static`, and a non-atom `viewer` is left out. 2026-11-28.

* [x] **Placeholders** — `placeholder` and `nonce` on `<.image>` and `<.picture>`, built by `Image.Components.Placeholder`. 2026-11-28.

* [x] **Source prefix** — `source_prefix` on all three components and `:source_prefix` on the URL builders. 2026-11-28.

* [x] **Signing attribute** — `sign` / `sign_expires_at` on all three components, `URL.sign/3`, and bad signing options no longer raise. 2026-11-28.

* [x] **`<.picture>` `:rest`** — `srcset` and `sizes` are attributes of `<.picture>`, applied to the fallback `<img>`. 2026-11-28.

* [x] **Intrinsic size and generated `srcset`** — `width`/`height` emitted on the `<img>`, `aspect_ratio` and `widths` added to both components. 2026-11-28.

* [x] **README layout claim** — the Acknowledgements no longer credit a layout vocabulary the code lacks. 2026-11-28.
