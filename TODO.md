# TODO

Work for `image_components`. Items 9–14 come from running the library against Mishka CMS at commit `39e115f`; the full list is in `~/Development/localize/mishka-gaps.md`.

## Open

* [ ] **Inline `style` in `<.iiif>`** — `:tiles` and `:viewer` set an inline `style` attribute, which a strict Content-Security-Policy (`style-src-attr` closed) refuses.

* [ ] **Non-positive dimensions reach the URL** — `build_pipeline/1` passes a `width` or `height` of `0` or less into the transform (`width=0,height=-5`).

## Blocked

* [ ] **Tighten the truncated-BlurHash test** — `Image.Blurhash.decode/3` returns a bare `{:error, :unexpected_end}` for `""` or `"L"`, against its `@spec`, so `Placeholder.from_blurhash/2` passes it through and its spec allows an atom. Blocked on the fix in `image`'s `Image.Blurhash.Base83`.

## Done

* [x] **`<.iiif>` raises on its render path** — `:tiles` falls back to `:static`, an unknown `mode` renders as `:static`, and a non-atom `viewer` is left out. 2026-11-28.

* [x] **Placeholders** — `placeholder` and `nonce` on `<.image>` and `<.picture>`, built by `Image.Components.Placeholder`. 2026-11-28.

* [x] **Source prefix** — `source_prefix` on all three components and `:source_prefix` on the URL builders. 2026-11-28.

* [x] **Signing attribute** — `sign` / `sign_expires_at` on all three components, `URL.sign/3`, and bad signing options no longer raise. 2026-11-28.

* [x] **`<.picture>` `:rest`** — `srcset` and `sizes` are attributes of `<.picture>`, applied to the fallback `<img>`. 2026-11-28.

* [x] **Intrinsic size and generated `srcset`** — `width`/`height` emitted on the `<img>`, `aspect_ratio` and `widths` added to both components. 2026-11-28.

* [x] **README layout claim** — the Acknowledgements no longer credit a layout vocabulary the code lacks. 2026-11-28.
