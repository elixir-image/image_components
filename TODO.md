# TODO

Work for `image_components`. Items 9–14 come from running the library against Mishka CMS at commit `39e115f`; the full list is in `~/Development/localize/mishka-gaps.md`.

## Open

* [ ] **Intrinsic size and generated `srcset`** — `<.image>` emits no `width`/`height` on the `<img>` (the attribute only sets the transform), so layouts shift, and it cannot generate `srcset`/`sizes` from a set of widths.

* [ ] **`<.picture>` `:rest`** — the fallback `<img>`'s `:rest` excludes `srcset` and `sizes`, so neither can be passed through.

* [ ] **Signing attribute** — the URL builders take `:sign` and `:sign_expires_at` but neither component exposes them, although `image_plug` needs signed URLs to be safe on a public endpoint. The builders also raise on a `:sign` value that is not a non-empty list.

* [ ] **Source prefix** — `src` is appended after the options, so `src="/uploads/cat.jpg"` forces `image_plug`'s resolver root to the whole static folder unless the host strips the prefix. Give hosts a way to state the source prefix.

* [ ] **Placeholders** — no placeholder support. Add it on top of `Image.Blurhash` or `Image.Lqip` without an inline `style` attribute, which a strict Content-Security-Policy (`style-src-attr` closed, as in Mishka) refuses.

## Done

* [x] **README layout claim** — the Acknowledgements no longer credit a layout vocabulary the code lacks. 2026-11-28.
