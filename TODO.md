# TODO

Work for `image_components`. Items 9–14 come from running the library against Mishka CMS at commit `39e115f`; the full list is in `~/Development/localize/mishka-gaps.md`.

## Open

* [ ] **Source prefix** — `src` is appended after the options, so `src="/uploads/cat.jpg"` forces `image_plug`'s resolver root to the whole static folder unless the host strips the prefix. Give hosts a way to state the source prefix.

* [ ] **Placeholders** — no placeholder support. Add it on top of `Image.Blurhash` or `Image.Lqip` without an inline `style` attribute, which a strict Content-Security-Policy (`style-src-attr` closed, as in Mishka) refuses.

* [ ] **`<.iiif mode={:tiles}>` raises on its render path** — it raises `ArgumentError` when `source_width` or `source_height` is missing, and divides by zero or never terminates for a `tile_width` or `scale_factor` of `0`. Found 2026-11-28 while adding signing.

* [ ] **Inline `style` in `<.iiif>`** — `:tiles` and `:viewer` set an inline `style` attribute, which a strict Content-Security-Policy (`style-src-attr` closed) refuses.

* [ ] **Non-positive dimensions reach the URL** — `build_pipeline/1` passes a `width` or `height` of `0` or less into the transform (`width=0,height=-5`).

## Done

* [x] **Signing attribute** — `sign` / `sign_expires_at` on all three components, `URL.sign/3`, and bad signing options no longer raise. 2026-11-28.

* [x] **`<.picture>` `:rest`** — `srcset` and `sizes` are attributes of `<.picture>`, applied to the fallback `<img>`. 2026-11-28.

* [x] **Intrinsic size and generated `srcset`** — `width`/`height` emitted on the `<img>`, `aspect_ratio` and `widths` added to both components. 2026-11-28.

* [x] **README layout claim** — the Acknowledgements no longer credit a layout vocabulary the code lacks. 2026-11-28.
