# Changelog

All notable changes to this project will be documented in this file. See [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [v0.6.0] — 2026-12-15

### Breaking changes

* Requires Image 1.3 and image_plug 0.6 (`{:image, "~> 1.3"}`, `{:image_plug, "~> 0.6"}`), whose `Format` has the `:jxl` type.

### Added

* JPEG XL output, `format={:jxl}`: Cloudinary `f_jxl` and imgix `fm=jxl`, the only CDNs whose URL returns one. `<.picture>` gives it a `<source type="image/jxl">` only when `formats` names it.

## [v0.5.0] — 2026-12-14

### Breaking changes

* Requires Image 1.1, image_plug 0.5 and Vix 0.45 (`{:image, "~> 1.1"}`, `{:image_plug, "~> 0.5"}`, `{:vix, "~> 0.45"}`). Vix 0.45 fixes a VM crash under concurrent streamed saves.

* A `gravity={:face}` crop on Cloudinary takes the centre where no face is found, as on the other CDNs, where it took the top: it is written `g_face:center`, not `g_face`.

* Pipelines use image_plug 0.5's names: `Image.Plug.Pipeline.Operations` for `Ops`, the `:operations` field for `:ops`, and `:x_position`/`:y_position` for `:pad_x`/`:pad_y`.

* A `quality` with no `format`, and a pipeline with the default output, is written with each CDN's automatic format, so Cloudflare and Cloudinary may answer with AVIF or WebP; pass a `format`, or `output: nil`, to avoid that.

* With no `fit`, or `:contain`, a `width` and `height` show the whole image within the box on every CDN, where ImageKit cropped it to the box and Cloudinary stretched it; pass `fit={:cover}` for an image that fills the box.

* With no `fit`, or `:contain`, Cloudflare enlarges an image smaller than `width` or `height`, as the other CDNs do; pass `fit={:scale_down}` to leave it at its own size.

* A `blur` or `sharpen`, an imgix `brightness` or `gamma`, and a Cloudinary `contrast` change in strength, to be alike on every CDN; a value chosen by eye on one needs choosing again.

* `sign` writes the signatures imgix (MD5) and ImageKit (HMAC-SHA1 of the URL after its endpoint, then the expiry) specify, where both refused the earlier ones; a server of your own that verifies the earlier ones refuses these.

### Added

* `rotate`, `trim` and `background` attributes on `<.image>` and `<.picture>`; `URL.cloudinary/2` now writes rotation (`a_`), background (`b_rgb:`) and trim (`e_trim`), and `URL.imagekit/2` trim (`t-`).

* A `:pad_extend` fit, imgix `fit=clamp`, which fills the box by repeating the edge pixels; the other providers write their pad.

* `URL.cloudinary/2` writes `:pad_extract` exactly, as a `c_crop` to the box, placed by the gravity, and then `c_mpad` in a later stage. With one side it is a plain resize on every CDN.

* Pipelines divided by `Operations.Stage` (image_plug's chained transformations) are written stage by stage by `URL.cloudinary/2` (`/`) and `URL.imagekit/2` (`:`); the single-stage providers join the stages.

* `URL.imgix/2` writes `Operations.Orientation` as `orient=N`, and `URL.cloudinary/2` writes orientation `1` as `a_ignore`.

* `:scale_up`, `:pad_scale_down`, `:pad_unscaled` and `:pad_extract` fits: Cloudflare `fit=scale-up` and the nearest `fit=pad`, Cloudinary `c_mfit`, `c_lpad` and `c_mpad`, imgix `fit=fillmax`, ImageKit `cm-pad_extract`.

* An `:aspect_crop` fit, written as Cloudflare `fit=aspect-crop` and imgix `fit=min`, and `:extract` on Cloudinary as `c_crop` with `x_`/`y_` for `{:crop_offset}`.

* ImageKit's `:outside` (`c-at_least`) and `:extract` (`cm-extract`) fits, and crop placement by `{:crop_offset, x, y}` (`x-`/`y-`) and `{:crop_center, x, y}` (`xc-`/`yc-`).

* A `{:focal, x, y}` gravity, image_plug's relative focal point that the crop centres on, written by `URL.imgix/2` as `crop=focalpoint&fp-x=&fp-y=`; the other providers drop it.

* A `{:pixel, x, y}` gravity, image_plug's focal point in source pixels, is accepted by the components and written by `URL.cloudinary/2` as `g_xy_center,x_,y_`; the other providers drop it.

### Fixed

* A pipeline with a side relative to the image, as image_plug reads Cloudinary `w_0.5`, imgix `w=0.5` and ImageKit `w-0.5`, is written on every provider that has one, where it raised.

* `URL.cloudinary/2` writes the offset of a padded image, so `c_pad,g_north,y_20` keeps its `y_20`.

* `URL.cloudflare/2` writes no `format=png`, which Cloudflare does not have: live, it is a PNG only for an image with alpha and a JPEG otherwise. A `<picture>` on Cloudflare has no PNG row.

* A baseline or progressive JPEG (`format={:baseline_jpeg}`, or `Format` `progressive: true | false`) is written in each CDN's own form: Cloudflare `baseline-jpeg`, Cloudinary `fl_progressive[:none]`, imgix `pjpg` and ImageKit `pr-true`; a Cloudinary JPEG with a quality and the CDNs' default, progressive above a size, adds `fl_progressive`, since `q_` alone makes it baseline. imgix wrote `:baseline_jpeg` as `pjpg`, which is progressive, and has no baseline JPEG, so it is now `jpg`.

* `iiif_quality={:bitonal}` is image_plug's `Threshold`, black and white, and only a `Threshold` is written as IIIF `bitonal`; a `Posterize` of two levels, which gives black and grey, no longer is.

* `region={:square}` and IIIF's `square` region, and `^max` for a resize that asks for the largest size and may enlarge (image_plug's `largest?`). A pixel region is written in whole pixels with no sign.

* `URL.cloudinary/2` and `URL.imgix/2` write the resize's `:face_fallback`, the gravity where no face is found: `g_face:center`, `g_face:auto`, `g_face:xy_center` or `g_face` (north), and `crop=faces,<edges>`, `faces,entropy` or `faces,focalpoint`.

* `URL.cloudinary/2` writes the offsets of an `:extract` placed by a compass gravity as `x_`/`y_`, which were dropped. A negative one is left out unless both offsets are from the start, as live Cloudinary then puts the box at the top left.

* `URL.imgix/2` writes the strength of a tint as the alpha of `monochrome=AARRGGBB`, where a partial one was written at full strength.

* An imgix or Cloudinary `brightness`, `contrast`, `saturation` or `gamma` that image_plug read from a URL is written back unchanged, where `bri=20` became `bri=10`, and is converted for another CDN.

* `saturation={0}` on Cloudinary is `e_grayscale`, close to the grey the other CDNs give, where it was `e_saturation:-100`, which is far from it.

* `URL.iiif/2` writes `dpr`, whole or not, as the size in device pixels (`width={400} dpr={2}` is `^800,`), where it was ignored.

* `URL.cloudflare/2` leaves out a format Cloudflare does not have, such as `:gif` or `:tiff`, where `format=gif` was an error.

* A `brightness`, `contrast`, `saturation` or `gamma` stays in each CDN's range, where `brightness={0}` was an error on Cloudinary, changed nothing on Cloudflare, and `saturation={2.5}` was `e_saturation:150`.

* `URL.cloudinary/2` writes a rotation in whole degrees, `rotate={22.5}` as `a_23`, since Cloudinary reads `a_22.5` as a turn of 22 degrees and then one of 5.

* The components render any attribute value: a number too large for a float, a list such as `[400 | 800]`, a `host` that is not text and an unknown `provider`, which shows `src` as given, all raised.

* Every `widths` row shows what `src` shows with the `:extract`, `:pad_unscaled` and `:pad_extract` fits and a gravity in pixels, and a `:scale_up` row has its stated width.

* `URL.iiif/2` writes a resize with no size as `max`, not `^max`, which asks for the largest enlargement the server allows.

* `<.iiif mode={:viewer}>` fits its fallback image in the viewer's box, where one narrower than `fallback_size` was an error.

* `<.picture>` writes a `<source>` only for a format the provider's URL can ask for, where IIIF labelled a JPEG `image/avif`; with no `formats`, IIIF gets none, since its servers need not have WebP.

* A `blur` or `sharpen` scales with each `widths` row, from `width`, so that a narrow row no longer looks more blurred than `src`.

* `URL.imagekit/2` leaves out a `{:crop_offset, x, y}` or `{:crop_center, x, y}` with a single dimension, where ImageKit answered with the image unresized.

* `URL.cloudinary/2` leaves out an `:auto`, `:face` or `{:pixel, x, y}` gravity where the fit does not crop, since Cloudinary answers 400 to it.

* `URL.cloudinary/2` writes a contrast on Cloudinary's own curve, `contrast={1.4}` as `e_contrast:63`, where `e_contrast:40` gave a contrast of about 1.2.

* `URL.imgix/2` writes a brightness at half the percentage, `brightness={1.4}` as `bri=20`, since imgix adds to each value where the other CDNs multiply.

* The README no longer gives `imagedelivery.net` as a `host` for `:cloudflare`: `/cdn-cgi/image/` URLs are served only from your own zone.

* `URL.imgix/2` writes a gamma on imgix's own scale, which is reversed: `gamma={1.4}` is `gam=-17` and lightens, as on the other CDNs, where `gam=40` darkened.

* `format={:auto}` is written as Cloudflare `format=auto`, Cloudinary `f_auto` and ImageKit `f-auto`; it was left out, so Cloudflare and Cloudinary never negotiated AVIF or WebP.

* A blur or sharpen that image_plug read from a CDN's URL is written back as it was, and to the other CDNs at about its strength; ImageKit writes an unsharp mask as `e-usm`.

* `URL.cloudinary/2` writes a vignette of strength 0 as `e_vignette:0`, a sharp-edged ellipse, where it was left out; `vignette={0}` on the components is still no vignette.

* `blur` and `sharpen` are about as strong on every CDN: sharpen was 10 times too strong on Cloudflare (above `1.0` an error) and weaker on Cloudinary, imgix's blur was 10 times too strong, and ImageKit's sharpen weakened above `1.0`.

* `URL.imagekit/2` writes a blur as `bl-N`, where N is the sigma, in place of `e-blur-`, which ImageKit ignored.

* `URL.cloudinary/2` writes each `e_` effect after the first in a component of its own, since Cloudinary applies only the last in a component, and a trim in one before the resize.

* A query on the source, such as the `?vsn=d` Phoenix adds to a digested path, stays the URL's query: imgix read `?vsn=d?w=100` as no transform and returned the original, and IIIF put it in the identifier.

* The source is percent-encoded on every provider (spaces, non-ASCII, `#`, `,`) before signing, escapes it already has are kept, and one with no leading slash no longer joins onto the imgix host.

* `URL.imgix/2` writes an absolute source as an escaped Web Proxy path, and `Image.Components.Signing.Cloudinary` leaves a query and a version out of what it signs and finds the delivery type under any `host` path.

* An ImageKit `sign_expires_at` is always written with 10 digits, so that a digit of a signed URL cannot be moved into its expiry to extend it.

* `URL.imgix/2` writes a pad with `fill=solid&fill-color=` (white by default), without which imgix does not pad, and `URL.cloudinary/2` writes `b_white` for a pad with no colour, where Cloudinary pads with transparency.

* The resize's own padding colour (`Operations.Resize` `:background`) is written on each CDN, and a colour with alpha is written as Cloudflare `rgba()`, imgix `AARRGGBB` and ImageKit `RRGGBBnn` (an opacity percentage).

* A rotation after the resize (`Operations.Rotate` with `before_resize: false`) is written in a later stage on Cloudinary and ImageKit, and as the turn before a resize to the turned box on Cloudflare; before, those CDNs rotated it first.

* `URL.imgix/2` writes a rotation counter-clockwise, as imgix reads it, so `rotate={90}` no longer turns the wrong way; IIIF swaps width and height for a quarter turn, which it applies after sizing.

* `:crop` never enlarges on Cloudinary (`c_lfill`, not `c_crop`, which cuts from the original) or imgix (`fit=min`, not `fit=crop`), and a fit Cloudinary lacks is `c_fit` rather than the stretching default.

* `URL.cloudflare/2` writes `:squeeze` as `fit=squeeze`, where `fit=contain` did not stretch, and `URL.iiif/2` writes `:scale_down`, `:cover`, `:crop` and `:pad` as `!w,h` instead of stretching.

* `URL.imagekit/2` writes crop modes as `cm-extract` and `cm-pad_resize`, which ImageKit ignored under `c-`, so `:pad` now pads.

* Background colours are written in each provider's form (`%23rrggbb`, `bg=rrggbb`, `bg-RRGGBB`) instead of a raw `#`, which ended Cloudflare and ImageKit URLs; rotation is normalised to `0...360`, and Cloudflare drops angles other than quarter turns.

* `URL.cloudflare/2` writes the corner gravities as focal points (`gravity=1x0`) rather than names Cloudflare lacks, and no longer raises on an integer focal coordinate.

* `{:xy, x, y}` reaches only Cloudflare, whose `XxY` is the slack fraction; imgix, Cloudinary and ImageKit drop it and centre the crop, since none of them positions a crop that way.

## [v0.3.0] — 2026-12-11

### Breaking changes

* Requires Image 1.0 and image_plug 0.4 (`{:image, "~> 1.0"}`, `{:image_plug, "~> 0.4"}`).

## [v0.2.0] — 2026-11-28

### Added

* `<.image>` and `<.picture>` emit the `<img>`'s `width` and `height`, deriving a missing one from the new `aspect_ratio` attribute.

* New `widths` attribute generates a width-descriptor `srcset` on `<.image>` and on every `<.picture>` row, with a default `sizes`; `srcset` and `sizes` are explicit attributes.

* New `sign` and `sign_expires_at` attributes on `<.image>`, `<.picture>` and `<.iiif>` sign every emitted URL; `Image.Components.URL.sign/3` signs a hand-built one.

* New `source_prefix` attribute and `:source_prefix` builder option remove a leading path such as `/uploads` from `src`, so an `image_plug` file resolver can be rooted at the uploads directory.

* New `placeholder` and `nonce` attributes show a blurred placeholder behind the `<img>`, through a `<style nonce>` element when a nonce is given; `Image.Components.Placeholder` builds one from an image or a BlurHash.

* New `nonce` attribute on `<.iiif>` moves the `:tiles` and `:viewer` sizing CSS into a `<style nonce>` element, for policies that refuse inline `style` attributes.

* Requires `image ~> 0.74`, whose `Image.Blurhash.decode/3` returns an `%Image.Error{}` for every invalid hash.

### Fixed

* A transform attribute outside its domain (`width={0}`, `quality={101}`, `blur="5"`, an unknown `fit` or `iiif_quality`) is left out of the URL instead of being emitted or raising.

* `<.iiif>` no longer raises while rendering: `:tiles` without a valid source size, or past 1024 tiles, renders as `:static`; a zero tile size or scale falls back to its default.

* An invalid `:sign` or `:sign_expires_at` leaves the URL unsigned instead of raising.

* `<.picture>` accepts `srcset` and `sizes` for its fallback `<img>`, which `:rest` used to drop; the `<source>` rows keep their own `srcset`.

* The README no longer credits a `:fixed | :constrained | :full_width` layout vocabulary, which the components do not have.

## [v0.1.1] — 2026-05-23

### Fixed

* The Cloudinary URL builder emits the `z_<n>` face-zoom token only when the gravity is `:face`; elsewhere Cloudinary read the rest of the path as the source and answered `source_not_found`.

## [v0.1.0] — 2026-05-23

Phoenix.Component wrappers and per-CDN URL builders for the [`elixir-image`](https://github.com/elixir-image) ecosystem. Same canonical `Image.Plug.Pipeline` IR drives every URL grammar, so a single attribute set yields equivalent URLs across providers — modulo each CDN's grammar gaps.

### Highlights

* `<.image>` — renders an `<img>` whose `src` is projected from the per-transform attribute set onto the chosen CDN's URL grammar.

* `<.picture>` — renders a `<picture>` with one `<source srcset>` per format (default `[:avif, :webp]`) plus a fallback `<img>`.

* `<.iiif>` — IIIF-specific component with three modes: `:static` (single `<img>`), `:tiles` (one `<img>` per tile from `source_width`/`source_height` + `tile_width`/`scale_factor`), and `:viewer` (a `<div>` carrying `data-iiif-*` for an OpenSeadragon / Mirador / Leaflet-IIIF hook).

* URL builders for five providers: `Image.Components.URL.cloudflare/2`, `cloudinary/2`, `imgix/2`, `imagekit/2`, and `iiif/2` (IIIF Image API 3.0, Compliance Level 2).

* `Image.Components.URL.iiif_info_url/1` — builds the canonical IIIF info.json discovery URL, honouring `:host` and `:iiif_prefix`.

* HMAC URL signing via `:sign` (and optional `:sign_expires_at`) on every builder — SHA-256 for Cloudflare/imgix, SHA-1 for ImageKit, base64url path-segment for Cloudinary.

* `region` and `iiif_quality` attributes on `<.image>` / `<.picture>` for IIIF region crops (`:full`, `{:pixels, …}`, `{:percent, …}`) and quality (`:default`, `:color`, `:gray`, `:bitonal`).

### Guides

* `guides/usage.md` — `<.image>` / `<.picture>` walk-through, host/mount config, face-aware crops, per-CDN encoding of adjust effects, content negotiation.

* `guides/responsive.md` — the four responsive-image problems (format, density, width-based `srcset`, art direction) with worked recipes and performance hints.

* `guides/environments.md` — running an in-process `image_plug` in dev/test and pointing at a real CDN edge in production.

* `guides/iiif.md` — IIIF provider walk-through covering URL shape, the per-attribute mapping table, deliberately-dropped concepts, and the `<.iiif>` component's three modes.
