defmodule Image.Components.URL do
  @moduledoc """
  Per-provider URL builders.

  Projects a canonical `t:Image.Plug.Pipeline.t/0` onto the URL
  grammar of each supported provider. The URL parsers in
  `image_plug`'s provider modules consume URLs and produce a
  `Pipeline`; these builders go the other way, `Pipeline` →
  provider-specific URL string, for the operations under "Coverage"
  below.

  Five providers are supported: four commercial image CDNs
  (Cloudflare Images, Cloudinary, imgix, ImageKit) plus
  [IIIF Image API 3.0](https://iiif.io/api/image/3.0/), the open
  standard implemented by cultural-heritage and academic image
  servers (Cantaloupe, Loris, IIPImage, Wellcome, Library of
  Congress, …). The same IR drives all five grammars, so an
  option set produces five URLs with comparable semantics — modulo
  the per-provider feature gaps.

  ## Coverage

  Implements the round-trip subset shared by the five providers:
  resize (width/height/fit/gravity/dpr), format/quality,
  blur/sharpen, brightness/contrast/saturation/gamma, rotate,
  trim, background, plus IIIF-specific `region` and named-quality
  (`gray`/`bitonal`) tokens. Each of these reaches only the
  providers that have it: EXIF orientation (Cloudinary and imgix),
  vignette (Cloudinary) and tint (imgix). Operations not natively
  expressible in a given provider's URL grammar are dropped silently
  and documented in the corresponding `image_plug` provider's
  conformance guide.

  These operations are not written for any provider, even one whose
  grammar has them: `Border`, `Rounded`, `Flip`, `Draw` (overlays),
  `DropShadow`, `Sepia`, `Pixelate`, `PixelateFaces`, `Opacity`,
  `Fade`, `ReplaceColor`, `Colorspace`, `IccTransform`, `Enhance` and
  `Segment` and `Posterize`, nor is a `Threshold` other than IIIF's
  `bitonal`, or
  ImageKit's `e-contrast` and `e-grayscale`. `image_plug` reads many
  of them, so a pipeline it parsed from a URL loses them when it is
  written back.

  ## Relative sizes

  `image_plug` reads a side below 1 in a Cloudinary, imgix or ImageKit
  URL as a fraction of the image's own side, `{:relative, 0.5, _}`, and
  it is written so for those three (`w_0.5`, `w=0.5`, `w-0.5`). imgix
  and ImageKit have no fraction above the whole side, so a larger one
  is written as the whole. Cloudinary's sides are both relative or both
  in pixels, so of one each the relative one is left out, and the
  placement of a crop is written only where it is of the same kind.
  IIIF writes one fraction for both sides, `pct:50`, the smaller of two.
  Cloudflare has none, so the side is left out. A side that is a ratio
  of a relative one is ImageKit's `ar-`, and is left out elsewhere.

  The offset of a padded image in its box (`:x_position` and `:y_position`) is
  Cloudinary's `x_` and `y_`, as is the offset of the box an `:extract`
  cuts from where its gravity puts it. No other provider has one.

  ## Rotation and the resize

  An `Operations.Rotate` with `before_resize: true` turns the image before it
  is resized, so the resize's width and height are those of the turned
  image; with `before_resize: false` it turns the resized image.
  Cloudinary and ImageKit rotate before resizing when the rotation is
  in the resize's stage, so a rotation after the resize is written in a
  later stage (`w_400,h_300,c_fill/a_90`, `tr:w-400,h-300:rt-90`).
  Cloudflare has one stage and turns only by quarter turns, so a turn
  after the resize is written as the same turn before a resize to the
  turned box, with the gravity turned too. IIIF sizes before it
  rotates, so a quarter turn before the resize swaps the size's width
  and height. imgix keeps the frame and zooms the turned image to fill
  it, so the order makes no difference there.

  ## Stages

  A pipeline divided by `Operations.Stage` is a chained transformation, each
  stage applied to the result of the one before, as image_plug reads a
  Cloudinary `/` or ImageKit `:` chain. Cloudinary and ImageKit write
  each stage in order, with the output settings in the first. Cloudflare,
  imgix and IIIF have one stage, so the stages are joined: a rotation in
  a stage after a resize that sizes the image is a rotation after the
  resize, and of any other op only the first of its kind is written.

  An `Operations.Orientation` replaces the EXIF orientation the CDN turns the
  image upright from: imgix writes it as `orient=N`, which turns the
  frame, and Cloudinary has a form only for orientation `1`, written
  `a_ignore` as a step of its own. Cloudflare, ImageKit and IIIF have
  none, so it is dropped there.

  ## Provider semantic differences

  The five providers do not all express adjust effects the same
  way:

    * **Cloudflare** takes brightness/contrast/saturation/gamma
      as raw multipliers (the same units as the IR; `1.0` = no
      change), up to 255. It ignores a brightness or contrast of
      `0`, so that is written as `0.001`.

    * **Cloudinary** and **imgix** take centred percentages in
      `-100..100`, where `0` = no change. The builders below
      convert: an IR value of `1.4` becomes `e_saturation:40` for
      Cloudinary and `sat=40` for imgix. Cloudinary applies one
      `e_` effect per component, so each further one is chained:
      `w_300,e_brightness:40/e_saturation:50`. Its contrast is a
      curve between 0.5 and 2, so `1.4` is `e_contrast:63`, where
      imgix's is `con=40`. imgix's brightness adds to each value
      rather than multiplying it, so it is written at half the
      percentage, which is the same at mid-grey: `1.4` is
      `bri=20`. Its gamma is neither centred nor the same way
      round, so `1.4`, which lightens, is `gam=-17`. A multiplier
      past the end of the provider's range is written as the end:
      `e_brightness` starts at `-99`, and `e_gamma` runs from `-50`
      to `150`. A saturation of `0.0` is Cloudinary's `e_grayscale`,
      which is close to the grey the other providers give, where its
      `e_saturation:-100` is far from it.

      An `Operations.Adjust` that `image_plug` read from a Cloudinary or
      imgix URL (its `:method` is `:hsl` or `:display_p3`) has that
      provider's own strengths. They are written back to the same
      provider as they were read, `con=40` as `con=40`, and converted
      as above for another.

    * **ImageKit** has only an unparameterised `e-contrast`
      toggle (auto-contrast). Brightness/contrast/saturation/
      gamma multipliers cannot be faithfully expressed in
      ImageKit URL form, so they are silently dropped — no
      approximation, by design. See
      `guides/image_kit_conformance.md` in `image_plug`.

    * **IIIF** has no parameterised adjust effects at all. Only
      `Adjust{saturation: 0.0}` round-trips, via the `gray`
      quality token in the URL's quality segment; everything else
      (brightness, contrast, gamma, non-zero saturation) is
      silently dropped. See `guides/iiif_conformance.md` in
      `image_plug`.

  An output format of `:auto`, the default of
  `Image.Plug.Pipeline.Operations.Format`, is each provider's content
  negotiation, by which it answers with AVIF or WebP where the browser's
  `Accept` header allows: Cloudflare `format=auto`, Cloudinary `f_auto`,
  imgix `auto=format,compress` and ImageKit `f-auto`. A pipeline with no
  output writes no format. IIIF has no negotiation and writes
  `:iiif_format`.

  A blur or sharpen is a sigma, written on each provider's own scale so
  that it is about as strong on each: `blur: 5.0` and `sharpen: 1.5` are
  Cloudflare's `blur=9` and `sharpen=1.5`, Cloudinary's `e_blur:425` and
  `e_sharpen:150`, imgix's `blur=43` and `sharp=30`, and ImageKit's
  `bl-5` and `e-sharpen-2`, whose steps are whole. Each stops at the
  provider's limit, a sigma of 5 for imgix's sharpen and 10 for
  Cloudflare's and ImageKit's. One that image_plug read from a provider's
  URL is written to that provider as it was, and to the others at about
  the same strength.

  Gravity differs too. **Cloudflare** has no corner names, so the
  four corner gravities are written as the focal point at that
  corner (`gravity=1x0` for `:north_east`). Each finer gravity is
  carried by one provider: `{:xy, x, y}`, the crop's position as a
  fraction of the slack, by **Cloudflare** (`gravity=0.25x0.75`);
  `{:focal, x, y}`, a relative focal point the crop centres on, by
  **imgix** (`crop=focalpoint&fp-x=0.25&fp-y=0.75`); and
  `{:pixel, x, y}`, a focal point in source pixels, by **Cloudinary**
  (`g_xy_center,x_216,y_432`). Cloudinary takes that one, `:auto` and
  `:face` only with a fit that crops (`:cover`, `:crop`, `:aspect_crop`
  and `:extract`), so with any other they are left out. Where no face
  is found, a `:face` crop uses the resize's `:face_fallback` gravity:
  Cloudinary writes it after `g_face` (`g_face:center`, `g_face:auto`,
  `g_face:xy_center`, or plain `g_face` for north) and imgix after
  `faces` (`crop=faces,top`); the others always centre it. **ImageKit** takes none of them; it
  places a crop in pixels by its top-left corner,
  `{:crop_offset, x, y}` (`x-`/`y-`), or its centre,
  `{:crop_center, x, y}` (`xc-`/`yc-`), in the resized image or, with
  the `:extract` fit, the original. Every provider drops a gravity it
  cannot express and centres the crop, and **IIIF** drops gravity
  entirely.

  Each fit keeps Cloudflare's meaning wherever a provider can express
  it: `:contain` may enlarge, `:scale_down` and `:crop` never do, and
  `:cover`, `:pad` and `:squeeze` fill the box. **Cloudinary**'s
  `:crop` is `c_lfill` and its `:extract` is `c_crop`, placed by
  `{:crop_offset, x, y}` as `x_`/`y_`. `:aspect_crop`, a crop to the
  box's aspect ratio that never enlarges, is Cloudflare's
  `fit=aspect-crop` and **imgix**'s `fit=min`, which is also imgix's
  nearest `:crop`. `:scale_up` enlarges only an image smaller than the
  box (Cloudflare `fit=scale-up`, Cloudinary `c_mfit`);
  `:pad_scale_down` fits without enlarging and pads (Cloudinary
  `c_lpad`, imgix `fit=fillmax`); `:pad_unscaled`
  pads without scaling (Cloudinary `c_mpad`). `:pad_extract` never
  scales and keeps the box: it pads where the image is smaller and cuts
  a section, placed by the gravity, where it is larger (ImageKit
  `cm-pad_extract`, and on Cloudinary a `c_crop` to the box followed by
  `c_mpad` in a later stage); elsewhere it is the nearest pad, which pads a smaller
  image the same way. With only a width or a height it is a plain
  resize. `:pad_extend` fits the image and fills the rest of
  the box by repeating its edge pixels, imgix's `fit=clamp`; the other
  providers write their pad, which fills it with a colour. Cloudflare's
  `fit=pad` enlarges a smaller image, so it is `:pad` and the nearest
  `:pad_scale_down`. **ImageKit** has no cover that never enlarges, so
  its `:crop` and `:aspect_crop` are a `:cover`; its `:outside`
  (`c-at_least`) and `:extract` (`cm-extract`) are its own. A fit
  Cloudinary lacks is written as `c_fit`, since its default stretches,
  and one the others lack is left out. **IIIF** cannot crop or pad, so
  every fit but `:contain` and `:squeeze` fits the whole image within
  the box (`!w,h`).

  A pad's colour is the resize's `:background` (`nil` for white,
  `:transparent`, or a colour), else the `Background` op's colour. imgix
  pads only when given a colour, so it is written
  `fill=solid&fill-color=`, white by default; Cloudinary pads with
  transparency by default, so a pad with no colour is written
  `b_white`. Cloudflare (`background=`) and ImageKit (`bg-`) pad in
  white without one. A colour with alpha is written in each provider's
  form: `rgba(R,G,B,A)` for Cloudflare, `RRGGBBAA` for Cloudinary,
  `AARRGGBB` for imgix, and `RRGGBBnn` for ImageKit, where `nn` is a
  percentage.

  ## Examples

      iex> alias Image.Plug.Pipeline
      iex> alias Image.Plug.Pipeline.Operations
      iex> p = %Pipeline{operations: [%Operations.Resize{width: 600}], output: %Operations.Format{type: :webp, quality: 80}}
      iex> Image.Components.URL.cloudflare(p, source_path: "/sample.jpg")
      "/cdn-cgi/image/width=600,fit=contain,format=webp,quality=80/sample.jpg"

  """

  alias Image.Plug.Pipeline
  alias Image.Plug.Pipeline.Operations

  @typedoc """
  Per-builder options, shared across the projectors. `:host`,
  `:cloudinary_account`, `:imagekit_endpoint` and `:iiif_prefix`
  take their default when given a value that is not text.

    * `:source_path` — the source's URL path, with or without a
      leading slash, or an absolute URL. Cloudflare, Cloudinary, and
      ImageKit append this after the options segment; imgix prepends
      it before the query string. Characters a URL cannot hold are
      percent-encoded, and escapes it already has are kept. A query,
      such as the `?vsn=d` Phoenix adds to a digested static path,
      stays the URL's query on every provider. Defaults to
      `\"/sample.jpg\"`.

    * `:host` — when supplied, prepended verbatim (e.g.
      `\"https://playground.example.com\"` or just
      `\"/img\"` to scope under a path). Default `\"\"` — relative
      URL.

    * `:cloudinary_account` — Cloudinary's `<cloud-name>`
      segment. Default `\"demo\"`.

    * `:imagekit_endpoint` — ImageKit's per-account endpoint
      segment. Default `\"demo\"`.

    * `:source_prefix` — a leading path removed from
      `:source_path` before it is placed in the URL. With
      `source_path: \"/uploads/site/cat.jpg\"` and
      `source_prefix: \"/uploads\"` the URL carries `/site/cat.jpg`,
      so an `image_plug` file resolver can be rooted at the uploads
      directory rather than the whole static folder. It matches whole
      path segments only (`\"/uploads\"` does not strip
      `/uploads-old/…`); a source that does not start with it, or a
      prefix that is not a non-empty string, leaves the path as
      given. Default `nil`.

    * `:sign` — a non-empty list of secret keys, the first of which
      signs the URL in the provider's own scheme: the API secret on
      Cloudinary, the secure URL token on imgix and the private key
      on ImageKit (`Image.Components.Signing.Cloudinary`, `.Imgix`
      and `.ImageKit`). Cloudflare's `/cdn-cgi/image/` and IIIF have
      none, so for them the path and query, a path `:host` such as
      `\"/img\"` included, are signed with the `?sig=` HMAC-SHA256
      that `Image.Plug.Signing` verifies. Any other value leaves the
      URL unsigned. Default `nil` (unsigned).

    * `:sign_expires_at` — a `DateTime` or unix-seconds integer
      the signature expires at. Ignored by Cloudinary, whose
      scheme has no expiry. Any other value leaves the URL
      unsigned. Default `nil` (no expiry).

  """
  @type options :: keyword()

  # Cloudflare has no corner names: a corner is the focal point at
  # that corner, `0x0` being top-left.
  @cloudflare_gravities %{
    center: "center",
    auto: "auto",
    face: "face",
    north: "top",
    south: "bottom",
    east: "right",
    west: "left",
    north_west: "0x0",
    north_east: "1x0",
    south_west: "0x1",
    south_east: "1x1"
  }

  # The compass points clockwise from the top, for turning a gravity
  # with the image.
  @compass [:north, :north_east, :east, :south_east, :south, :south_west, :west, :north_west]
  @compass_turn Map.new(@compass, &{&1, true})

  # The fits that pad the image to its box, so its padding colour is drawn.
  # `:pad_extend` fills the box with the image's edge pixels on imgix,
  # and is a plain pad on the providers that write it as their nearest.
  @pad_fits [:pad, :pad_scale_down, :pad_unscaled, :pad_extract, :pad_extend]

  # The fits that cut the image on Cloudinary. See `cloudinary_placement/1`.
  @cloudinary_crops [:cover, :crop, :aspect_crop, :extract]

  # The reserved characters a source's path or query carries as they are,
  # and the `%` of an escape. See `percent_encode/1`.
  @source_delimiters ~c"/:@?!$&'()*+;=%"

  # Far above the multiplier at which any provider stops, so that its
  # percentage cannot overflow a float.
  @max_multiplier 1.0e6

  # Far above the side of any image, so that a density cannot overflow it.
  @longest_side 1_000_000_000_000

  defguardp is_pixel(value) when is_integer(value) and value >= 0

  @doc """
  Projects the pipeline onto the Cloudflare Images URL grammar: `<host>/cdn-cgi/image/<options>/<source>`.

  ### Arguments

  * `pipeline` is an `Image.Plug.Pipeline.t()`.

  * `options` is a keyword list — see the Options section.

  ### Options

  * `:source_path` is the URL-relative source path. Defaults to `\"/sample.jpg\"`.

  * `:source_prefix` is a leading path removed from `:source_path` before it is placed in the URL, such as `\"/uploads\"`. See the `t:options/0` type. Defaults to `nil`.

  * `:host` is prepended verbatim — e.g. `\"https://playground.example.com\"` or `\"/img\"` to scope under a path. Defaults to `\"\"` (relative URL).

  ### Returns

  * The projected URL as a string. Cloudflare requires at least one option; when the pipeline projects to nothing, `format=auto` is emitted, which lets Cloudflare choose the format, or `metadata=copyright`, its default, when the pipeline asks for a format Cloudflare cannot name, such as a PNG.

  ### Example

      iex> alias Image.Plug.Pipeline
      iex> alias Image.Plug.Pipeline.Operations
      iex> p = %Pipeline{operations: [%Operations.Resize{width: 200}], output: nil}
      iex> Image.Components.URL.cloudflare(p, source_path: "/abc.jpg")
      "/cdn-cgi/image/width=200,fit=contain/abc.jpg"

  """
  @spec cloudflare(Pipeline.t(), options()) :: String.t()
  def cloudflare(%Pipeline{} = pipeline, options \\ []) do
    options_segment =
      pipeline
      |> single_stage()
      |> cloudflare_options()
      |> Enum.join(",")

    source = relative_source(options)
    host = text_option(options, :host, "")

    url =
      case options_segment do
        "" -> "#{host}/cdn-cgi/image/#{cloudflare_no_options(pipeline.output)}/#{source}"
        seg -> "#{host}/cdn-cgi/image/#{seg}/#{source}"
      end

    maybe_sign(url, options, :cloudflare)
  end

  @doc """
  Projects the pipeline onto the Cloudinary URL grammar: `<host>/<account>/image/upload/<options>/<source>`.

  ### Arguments

  * `pipeline` is an `Image.Plug.Pipeline.t()`.

  * `options` is a keyword list — see the Options section.

  ### Options

  * `:source_path` is the URL-relative source path. Defaults to `\"/sample.jpg\"`.

  * `:source_prefix` is a leading path removed from `:source_path` before it is placed in the URL, such as `\"/uploads\"`. See the `t:options/0` type. Defaults to `nil`.

  * `:host` is prepended verbatim. Defaults to `\"\"` (relative URL).

  * `:cloudinary_account` is the `<cloud-name>` segment. Defaults to `\"demo\"`.

  ### Returns

  * The projected URL as a string. When the pipeline projects to no options, the `tr:` segment is omitted and the URL collapses to `<host>/<account>/image/upload/<source>`.

  ### Example

      iex> alias Image.Plug.Pipeline
      iex> alias Image.Plug.Pipeline.Operations
      iex> p = %Pipeline{operations: [%Operations.Resize{width: 200}], output: nil}
      iex> Image.Components.URL.cloudinary(p, source_path: "/abc.jpg")
      "/demo/image/upload/w_200/abc.jpg"

  """
  @spec cloudinary(Pipeline.t(), options()) :: String.t()
  def cloudinary(%Pipeline{} = pipeline, options \\ []) do
    options_segment =
      [
        cloudinary_orientation(find_op(pipeline, Operations.Orientation)),
        chained_segment(cloudinary_pad_extract(pipeline), &cloudinary_components/1, "/")
      ]
      |> Enum.reject(&(&1 == ""))
      |> Enum.join("/")

    source = relative_source(options)
    account = text_option(options, :cloudinary_account, "demo")
    host = text_option(options, :host, "")

    url =
      case options_segment do
        "" -> "#{host}/#{account}/image/upload/#{source}"
        seg -> "#{host}/#{account}/image/upload/#{seg}/#{source}"
      end

    maybe_sign(url, options, :cloudinary)
  end

  @doc """
  Projects the pipeline onto the imgix URL grammar: `<host>/<source>?<options>`.

  ### Arguments

  * `pipeline` is an `Image.Plug.Pipeline.t()`.

  * `options` is a keyword list — see the Options section.

  ### Options

  * `:source_path` is the URL-relative source path. Defaults to `\"/sample.jpg\"`.

  * `:source_prefix` is a leading path removed from `:source_path` before it is placed in the URL, such as `\"/uploads\"`. See the `t:options/0` type. Defaults to `nil`.

  * `:host` is prepended verbatim. Defaults to `\"\"` (relative URL).

  ### Returns

  * The projected URL as a string. When the pipeline projects to no options, the `?…` query string is omitted and only `<host><source>` remains.

  ### Example

      iex> alias Image.Plug.Pipeline
      iex> alias Image.Plug.Pipeline.Operations
      iex> p = %Pipeline{operations: [%Operations.Resize{width: 200}], output: nil}
      iex> Image.Components.URL.imgix(p, source_path: "/abc.jpg")
      "/abc.jpg?w=200"

  """
  @spec imgix(Pipeline.t(), options()) :: String.t()
  def imgix(%Pipeline{} = pipeline, options \\ []) do
    {path, source_query} = imgix_source(encoded_source(options))
    host = text_option(options, :host, "")

    query =
      pipeline
      |> single_stage()
      |> imgix_options()
      |> imgix_query(source_query)

    url =
      case query do
        "" -> "#{host}/#{path}"
        q -> "#{host}/#{path}?#{q}"
      end

    maybe_sign(url, options, :imgix)
  end

  @doc """
  Projects the pipeline onto the ImageKit URL grammar: `<host>/<endpoint>/tr:<options>/<source>`.

  ### Arguments

  * `pipeline` is an `Image.Plug.Pipeline.t()`.

  * `options` is a keyword list — see the Options section.

  ### Options

  * `:source_path` is the URL-relative source path. Defaults to `\"/sample.jpg\"`.

  * `:source_prefix` is a leading path removed from `:source_path` before it is placed in the URL, such as `\"/uploads\"`. See the `t:options/0` type. Defaults to `nil`.

  * `:host` is prepended verbatim. Defaults to `\"\"` (relative URL).

  * `:imagekit_endpoint` is the per-account endpoint segment. Defaults to `\"demo\"`.

  ### Returns

  * The projected URL as a string. When the pipeline projects to no options, the `tr:` segment is omitted and the URL collapses to `<host>/<endpoint>/<source>`.

  ### Example

      iex> alias Image.Plug.Pipeline
      iex> alias Image.Plug.Pipeline.Operations
      iex> p = %Pipeline{operations: [%Operations.Resize{width: 200}], output: nil}
      iex> Image.Components.URL.imagekit(p, source_path: "/abc.jpg")
      "/demo/tr:w-200/abc.jpg"

  """
  @spec imagekit(Pipeline.t(), options()) :: String.t()
  def imagekit(%Pipeline{} = pipeline, options \\ []) do
    options_segment = chained_segment(pipeline, &[imagekit_options(&1)], ":")
    source = relative_source(options)
    endpoint = text_option(options, :imagekit_endpoint, "demo")
    host = text_option(options, :host, "")

    url =
      case options_segment do
        "" -> "#{host}/#{endpoint}/#{source}"
        seg -> "#{host}/#{endpoint}/tr:#{seg}/#{source}"
      end

    maybe_sign(url, options, :imagekit)
  end

  @doc """
  Projects the pipeline onto the [IIIF Image API 3.0](https://iiif.io/api/image/3.0/) URL grammar: `<host><prefix>/<identifier>/<region>/<size>/<rotation>/<quality>.<format>`.

  ### Arguments

  * `pipeline` is an `Image.Plug.Pipeline.t()`.

  * `options` is a keyword list — see the Options section.

  ### Options

  * `:source_path` is the URL-relative source path used as the IIIF identifier. Leading `/` is stripped; embedded `/` characters are percent-encoded as `%2F` per the spec, and the path's own query follows the whole URL. Defaults to `\"/sample.jpg\"`.

  * `:source_prefix` is a leading path removed from `:source_path` before it is placed in the URL, such as `\"/uploads\"`. See the `t:options/0` type. Defaults to `nil`.

  * `:host` is prepended verbatim — e.g. `\"https://iiif.example.org\"` or `\"\"` for a relative URL.

  * `:iiif_prefix` is the server's IIIF version prefix (the `/{prefix}` segment in the spec). Typical values: `\"/iiif/3\"` for an Image API 3.0 server, `\"/cantaloupe/iiif/3\"` for Cantaloupe deployments. Defaults to `\"/iiif/3\"`.

  * `:iiif_format` is the format extension used when the pipeline's output `Format.type` is `:auto` (IIIF requires an explicit format in the URL). Defaults to `:jpeg`.

  ### Returns

  * The projected URL as a string. The five positional segments are always emitted: `region`, `size`, `rotation`, `quality.format`. A pipeline with no transforms produces `<host>/iiif/3/<id>/full/max/0/default.jpg`.

  ### Conformance gaps

  IIIF's URL grammar is narrower than the IR. The following ops project to `default` / `max` / `full` rather than the requested transform — see `guides/iiif.md` (in `image_plug`) for the per-op detail:

    * `Resize{fit: :cover}` — IIIF cannot express "scale-to-fill plus centred crop" in one URL. Drop and use `:contain` or `:squeeze` instead, or supply an explicit `Crop` op for the region you want.

    * A fit that never enlarges (`:scale_down`, `:crop`, `:pad`) with one dimension — written `w,` or `,h`, which is an error when the image is smaller. Use `:contain` where it may be.

    * `Blur`, `Sharpen`, `Vignette`, `Tint`, `Background`, non-grayscale `Adjust`, `face_zoom`, `gravity` — silently dropped. The IIIF spec scopes to a small set of geometric and quality transforms; effects are out of scope.

  ### Examples

      iex> alias Image.Plug.Pipeline
      iex> alias Image.Plug.Pipeline.Operations
      iex> p = %Pipeline{operations: [%Operations.Resize{width: 600}], output: %Operations.Format{type: :jpeg, quality: 80}}
      iex> Image.Components.URL.iiif(p, source_path: "/cat.jpg", host: "https://iiif.example.org")
      "https://iiif.example.org/iiif/3/cat.jpg/full/^600,/0/default.jpg"

      iex> alias Image.Plug.Pipeline
      iex> Image.Components.URL.iiif(%Pipeline{operations: [], output: nil}, source_path: "/cat.jpg")
      "/iiif/3/cat.jpg/full/max/0/default.jpg"

  """
  @spec iiif(Pipeline.t(), options()) :: String.t()
  def iiif(%Pipeline{} = pipeline, options \\ []) do
    pipeline = single_stage(pipeline)
    {identifier, source_query} = iiif_source(encoded_source(options))
    host = text_option(options, :host, "")
    prefix = text_option(options, :iiif_prefix, "/iiif/3")
    fmt_default = Keyword.get(options, :iiif_format, :jpeg)

    region = iiif_region(find_op(pipeline, Operations.Crop))

    size =
      pipeline
      |> iiif_rotated_resize()
      |> iiif_sides()
      |> iiif_size()

    rotation = iiif_rotation(find_op(pipeline, Operations.Rotate))
    quality = iiif_quality(pipeline)
    format = iiif_format_extension(pipeline.output, fmt_default)

    url = "#{host}#{prefix}/#{identifier}/#{region}/#{size}/#{rotation}/#{quality}.#{format}"

    url
    |> append_query(source_query)
    |> maybe_sign(options, :iiif)
  end

  @doc """
  Builds the URL of an IIIF identifier's [`info.json` discovery
  document](https://iiif.io/api/image/3.0/#5-image-information).

  This is the entry point a deep-zoom viewer (OpenSeadragon, Mirador,
  Leaflet-IIIF) reads to discover the source dimensions, available
  tile sizes, supported features, and rendering profile. It is also
  the canonical IIIF identity URL — the same URL appears as `id` in
  the `info.json` body.

  ### Arguments

  * `options` is a keyword list — see the Options section.

  ### Options

  * `:source_path` is the URL-relative source path used as the IIIF
    identifier. Default `\"/sample.jpg\"`.

  * `:source_prefix` is a leading path removed from `:source_path` before it is placed in the URL, such as `\"/uploads\"`. See the `t:options/0` type. Defaults to `nil`.

  * `:host` is prepended verbatim. Default `\"\"`.

  * `:iiif_prefix` is the server's IIIF version prefix. Default
    `\"/iiif/3\"`.

  ### Returns

  * The URL of the `info.json` document as a string.

  ### Examples

      iex> Image.Components.URL.iiif_info_url(source_path: "/cat.jpg", host: "https://iiif.example.org")
      "https://iiif.example.org/iiif/3/cat.jpg/info.json"

      iex> Image.Components.URL.iiif_info_url(source_path: "/sub/cat.jpg")
      "/iiif/3/sub%2Fcat.jpg/info.json"

  """
  @spec iiif_info_url(options()) :: String.t()
  def iiif_info_url(options \\ []) do
    {identifier, _source_query} = iiif_source(encoded_source(options))
    host = text_option(options, :host, "")
    prefix = text_option(options, :iiif_prefix, "/iiif/3")
    "#{host}#{prefix}/#{identifier}/info.json"
  end

  # ─── shared helpers ──────────────────────────────────────────────

  # A part of the URL that the caller gives as text. Anything that is not
  # text gives the default rather than raising.
  defp text_option(options, key, default) do
    options
    |> Keyword.get(key)
    |> text(default)
  end

  defp text(value, default) when is_binary(value) do
    if String.valid?(value) do
      value
    else
      default
    end
  end

  defp text(value, _default)
       when is_atom(value) and not is_nil(value) and not is_boolean(value) do
    Atom.to_string(value)
  end

  defp text(value, _default) when is_integer(value) do
    Integer.to_string(value)
  end

  # A `URI`, such as a Phoenix endpoint's `struct_url/0`. One with a host and
  # a relative path has no string form.
  defp text(%URI{host: host, path: path} = uri, _default)
       when is_binary(host) and (path in [nil, ""] or binary_part(path, 0, 1) == "/") do
    URI.to_string(uri)
  end

  defp text(_value, default) do
    default
  end

  # The source as every provider but imgix and IIIF carries it: the path,
  # relative to what comes before it, and the source's own query.
  defp relative_source(options) do
    {path, query} = encoded_source(options)
    append_query(path, query)
  end

  # `:source_path` as `{path, query}`, percent-encoded, with
  # `:source_prefix` and the leading slash removed from the path. The
  # query is `""` when there is none. The source is a URL or a URL's
  # path, so its first `?` starts a query (`?vsn=d` on a digested
  # static path) and an escape it already has is kept; every other
  # character a URL cannot hold is escaped.
  defp encoded_source(options) do
    source = Keyword.get(options, :source_path, "/sample.jpg")
    encode_source(source, Keyword.get(options, :source_prefix))
  end

  defp encode_source(source, prefix) when is_binary(source) do
    {path, query} = split_query(source)

    path =
      path
      |> percent_encode()
      |> strip_source_prefix(encode_prefix(prefix))
      |> trim_leading_slash()

    {path, percent_encode(query)}
  end

  defp encode_source(_source, _prefix) do
    {"", ""}
  end

  defp encode_prefix(prefix) when is_binary(prefix) do
    percent_encode(prefix)
  end

  defp encode_prefix(_prefix) do
    nil
  end

  defp split_query(url) do
    case String.split(url, "?", parts: 2) do
      [path, query] -> {path, query}
      [path] -> {path, ""}
    end
  end

  defp append_query(url, "") do
    url
  end

  defp append_query(url, query) do
    "#{url}?#{query}"
  end

  # Escapes what a URL's path or query cannot hold, and a `%` that
  # starts no escape. A `#` is part of a file name, since a fragment
  # means nothing to a CDN, and a `,` is escaped because one at the end
  # of a URL ends its `srcset` row.
  defp percent_encode(text) do
    ~r/%(?![0-9A-Fa-f]{2})/
    |> Regex.replace(text, "%25")
    |> URI.encode(&source_character?/1)
  end

  defp source_character?(character) do
    URI.char_unreserved?(character) or character in @source_delimiters
  end

  # An absolute source (imgix's Web Proxy, or an IIIF identifier that is
  # a URL) is one escaped path segment, its own query included.
  defp escape_absolute(path, query) do
    path
    |> append_query(query)
    |> URI.encode(&URI.char_unreserved?/1)
  end

  defp absolute?(path) do
    String.match?(path, ~r/\Ahttps?:\/\//i)
  end

  # Removes `prefix` from the front of `source` when it matches
  # whole path segments, keeping a leading `/`. Leading and
  # trailing slashes on either side are not significant. Anything
  # that does not match leaves `source` as given.
  defp strip_source_prefix(source, prefix) when is_binary(source) and is_binary(prefix) do
    case String.trim(prefix, "/") do
      "" -> source
      segments -> strip_prefix_segments(source, segments <> "/")
    end
  end

  defp strip_source_prefix(source, _prefix) do
    source
  end

  defp strip_prefix_segments(source, lead) do
    relative = trim_leading_slash(source)
    lead_size = byte_size(lead)
    rest_size = byte_size(relative) - lead_size

    if rest_size > 0 and String.starts_with?(relative, lead) do
      "/" <> binary_part(relative, lead_size, rest_size)
    else
      source
    end
  end

  defp trim_leading_slash("/" <> rest) do
    rest
  end

  defp trim_leading_slash(s) do
    s
  end

  defp find_op(pipeline, module) do
    Enum.find(pipeline.operations, fn op -> op.__struct__ == module end)
  end

  # Cloudinary and ImageKit chain transformations, each applied to the
  # result of the one before: the pipeline's stages, as `Operations.Stage`
  # divides them, are written in order and joined by `separator`. The
  # output settings belong to the whole delivery and go in the first.
  # `stage_components` gives a stage as the lists of options it takes to
  # write it, one for each chained transformation.
  defp chained_segment(pipeline, stage_components, separator) do
    pipeline.operations
    |> chain_stages()
    |> Enum.with_index()
    |> Enum.map(fn {ops, index} ->
      %{pipeline | operations: ops, output: stage_output(pipeline, index)}
    end)
    |> Enum.flat_map(stage_components)
    |> Enum.map(&Enum.join(&1, ","))
    |> Enum.reject(&(&1 == ""))
    |> Enum.join(separator)
  end

  defp stage_output(pipeline, 0) do
    pipeline.output
  end

  defp stage_output(_pipeline, _index) do
    nil
  end

  # The ops of each stage. Both CDNs rotate before resizing within a
  # stage, so a rotation that comes after the resize is moved to a stage
  # of its own, after the resize's.
  defp chain_stages(ops) do
    case split_stages(ops) do
      [] -> [[]]
      stages -> Enum.flat_map(stages, &split_rotation/1)
    end
  end

  defp split_stages(ops) do
    ops
    |> Enum.chunk_by(&match?(%Operations.Stage{}, &1))
    |> Enum.reject(&match?([%Operations.Stage{} | _], &1))
  end

  # With one side `:pad_extract` has no box to pad to or cut by, and is a
  # plain resize, as on the live ImageKit and in image_plug. ImageKit's own
  # URL says so without this.
  defp without_box(%Operations.Resize{fit: :pad_extract, width: width, height: height} = resize)
       when is_nil(width) != is_nil(height) do
    %{resize | fit: :contain, gravity: :center}
  end

  defp without_box(op) do
    op
  end

  defp split_rotation(ops) do
    case rotation_after_resize(%Pipeline{operations: ops}) do
      %Operations.Rotate{} = rotate -> [List.delete(ops, rotate), [rotate]]
      nil -> [ops]
    end
  end

  # Cloudflare, imgix and IIIF have one stage, so the stages are joined
  # into one, and a rotation in a stage after a resize that sizes the
  # image is a rotation after the resize. The first op of each kind is
  # the one written.
  defp single_stage(%Pipeline{operations: ops} = pipeline) do
    {ops, _sized?} =
      ops
      |> Enum.map(&without_box/1)
      |> split_stages()
      |> Enum.flat_map_reduce(false, fn stage, sized? ->
        resize = Enum.find(stage, &match?(%Operations.Resize{}, &1))
        {Enum.map(stage, &after_sizing(&1, sized?)), sized? or sizes?(resize)}
      end)

    %{pipeline | operations: ops}
  end

  defp after_sizing(%Operations.Rotate{} = rotate, true) do
    %{rotate | before_resize: false}
  end

  defp after_sizing(op, _sized?) do
    op
  end

  # The pipeline's rotation when it follows a resize that sizes the
  # image; `nil` otherwise.
  defp rotation_after_resize(pipeline) do
    rotate = find_op(pipeline, Operations.Rotate)
    resize = find_op(pipeline, Operations.Resize)

    if after_resize?(rotate) and sizes?(resize) do
      rotate
    end
  end

  defp after_resize?(%Operations.Rotate{before_resize: false, angle: angle})
       when is_number(angle) do
    not is_nil(rotation(angle))
  end

  defp after_resize?(_rotate) do
    false
  end

  defp sizes?(%Operations.Resize{width: nil, height: nil, size_pct: nil}) do
    false
  end

  defp sizes?(%Operations.Resize{}) do
    true
  end

  defp sizes?(_resize) do
    false
  end

  # Cloudflare has one stage, which rotates before resizing, and turns
  # only by quarter turns. Turning after a resize gives the image that
  # turning first and then fitting the turned box gives, with the
  # gravity turned with the image, so the pipeline is rewritten that way.
  defp rotate_before_resize(pipeline) do
    case rotation_after_resize(pipeline) do
      %Operations.Rotate{angle: angle} = rotate when is_number(angle) ->
        resize = find_op(pipeline, Operations.Resize)
        turned = turn_resize(resize, rotation(angle))

        ops =
          Enum.map(pipeline.operations, fn
            ^rotate -> %{rotate | before_resize: true}
            ^resize -> turned
            op -> op
          end)

        %{pipeline | operations: ops}

      nil ->
        pipeline
    end
  end

  defp turn_resize(%Operations.Resize{} = resize, degrees) when degrees in [90, 270] do
    %{
      resize
      | width: resize.height,
        height: resize.width,
        gravity: turn_gravity(resize.gravity, degrees)
    }
  end

  defp turn_resize(%Operations.Resize{} = resize, 180) do
    %{resize | gravity: turn_gravity(resize.gravity, 180)}
  end

  defp turn_resize(resize, _degrees) do
    resize
  end

  # A clockwise turn moves the top of the image to its right: `(x, y)`
  # becomes `(1 - y, x)` for a quarter turn.
  defp turn_gravity({form, x, y}, degrees)
       when form in [:xy, :focal] and is_number(x) and is_number(y) do
    case degrees do
      90 -> {form, 1 - y, x}
      180 -> {form, 1 - x, 1 - y}
      270 -> {form, y, 1 - x}
    end
  end

  defp turn_gravity(gravity, degrees) when is_map_key(@compass_turn, gravity) do
    steps = div(degrees, 45)
    index = Enum.find_index(@compass, &(&1 == gravity))
    Enum.at(@compass, rem(index + steps, 8))
  end

  defp turn_gravity(gravity, _degrees) do
    gravity
  end

  @doc """
  Signs a URL built for `provider`, as the `:sign` option of the
  builders does.

  Use it for a URL assembled outside the builders, such as an IIIF
  tile URL. The URL is signed with the first key, in the provider's
  scheme.

  ### Arguments

  * `url` is the URL to sign: absolute, or a path.

  * `provider` is one of `:cloudflare`, `:cloudinary`, `:imgix`,
    `:imagekit` or `:iiif`.

  * `options` is a keyword list of options.

  ### Options

  * `:sign` is a non-empty list of non-empty secret-key strings.

  * `:sign_expires_at` is a `DateTime` or unix-seconds integer at
    which the signature expires. Ignored by Cloudinary.

  * `:host` and `:imagekit_endpoint` are what the URL starts with, as
    given to `imagekit/2`. ImageKit does not sign them. Without them its
    endpoint is taken to be the path's first segment.

  ### Returns

  * The signed URL, or

  * `url` unchanged when `:sign` is absent or either option is not
    a value described above. A back-end that requires signatures
    refuses the unsigned URL.

  ### Examples

      iex> Image.Components.URL.sign("/iiif/3/cat.jpg/full/max/0/default.jpg", :iiif, sign: ["secret"])
      ...> |> String.starts_with?("/iiif/3/cat.jpg/full/max/0/default.jpg?sig=")
      true

      iex> Image.Components.URL.sign("/cat.jpg", :iiif, sign: "secret")
      "/cat.jpg"

  """
  @spec sign(String.t(), atom(), options()) :: String.t()
  def sign(url, provider, options) when is_binary(url) and is_list(options) do
    maybe_sign(url, options, provider)
  end

  # Dispatch a built URL to the right per-provider signer when
  # `:sign` is supplied in the options. The signer takes the
  # request path-and-query (origin stripped, since no
  # signature covers it) and returns it with the
  # vendor-specific signature appended. Each vendor uses a
  # different algorithm and parameter name — see the per-provider
  # `Image.Components.Signing.*` modules.
  defp maybe_sign(url, _options, provider)
       when provider not in [:cloudflare, :cloudinary, :imgix, :imagekit, :iiif] do
    url
  end

  defp maybe_sign(url, options, provider) do
    case signing(options) do
      {:ok, {keys, sign_options}} ->
        {origin, path} = split_origin(url)
        signer = signer_for(provider)
        origin <> signer.sign(path, keys, sign_options ++ signer_options(provider, options))

      :unsigned ->
        url
    end
  end

  # `{:ok, {keys, signer_options}}` when `:sign` is a non-empty list
  # of non-empty binary keys and `:sign_expires_at` is absent, an
  # integer or a `DateTime`. Anything else is `:unsigned`: the URL
  # is left unsigned rather than raised on, and a back-end that
  # requires signatures refuses it (fails closed). An invalid
  # expiry never yields a signed URL without one.
  defp signing(options) do
    with {:ok, keys} <- signing_keys(Keyword.get(options, :sign)),
         {:ok, sign_options} <- signing_expiry(Keyword.get(options, :sign_expires_at)) do
      {:ok, {keys, sign_options}}
    end
  end

  defp signing_keys([_ | _] = keys) do
    if not List.improper?(keys) and Enum.all?(keys, &valid_signing_key?/1) do
      {:ok, keys}
    else
      :unsigned
    end
  end

  defp signing_keys(_keys) do
    :unsigned
  end

  defp valid_signing_key?(key) do
    is_binary(key) and byte_size(key) > 0
  end

  defp signing_expiry(nil) do
    {:ok, []}
  end

  defp signing_expiry(unix) when is_integer(unix) do
    {:ok, [expires_at: unix]}
  end

  defp signing_expiry(%DateTime{} = expires_at) do
    {:ok, [expires_at: expires_at]}
  end

  defp signing_expiry(_expires_at) do
    :unsigned
  end

  # ImageKit signs what follows its URL endpoint, which is the host and
  # the endpoint segment.
  defp signer_options(:imagekit, options) do
    host = text_option(options, :host, "")
    endpoint = text_option(options, :imagekit_endpoint, "demo")
    {_origin, path} = split_origin("#{host}/#{endpoint}")
    [endpoint: path]
  end

  defp signer_options(_provider, _options) do
    []
  end

  defp signer_for(:cloudflare) do
    Image.Components.Signing
  end

  defp signer_for(:cloudinary) do
    Image.Components.Signing.Cloudinary
  end

  defp signer_for(:imgix) do
    Image.Components.Signing.Imgix
  end

  defp signer_for(:imagekit) do
    Image.Components.Signing.ImageKit
  end

  # IIIF doesn't have a standard URL-signing scheme — IIIF Auth API
  # 2.0 uses cookie/token-based access control at the protocol
  # level, not URL signatures. Fall back to the Cloudflare-style
  # generic HMAC for callers that want SOMETHING; document this
  # as not standardised.
  defp signer_for(:iiif) do
    Image.Components.Signing
  end

  defp split_origin("http://" <> _ = url) do
    split_origin_at_path(url)
  end

  defp split_origin("https://" <> _ = url) do
    split_origin_at_path(url)
  end

  defp split_origin(path) do
    {"", path}
  end

  defp split_origin_at_path(url) do
    case String.split(url, "/", parts: 4) do
      [scheme, "", host, rest] -> {scheme <> "//" <> host, "/" <> rest}
      _ -> {"", url}
    end
  end

  # ─── Cloudflare projection ────────────────────────────────────────

  defp cloudflare_options(pipeline) do
    pipeline = rotate_before_resize(pipeline)

    [
      cloudflare_resize(find_op(pipeline, Operations.Resize)),
      cloudflare_format(pipeline.output),
      cloudflare_adjust(find_op(pipeline, Operations.Adjust)),
      cloudflare_blur_sharpen(pipeline),
      cloudflare_rotate(find_op(pipeline, Operations.Rotate)),
      cloudflare_trim(find_op(pipeline, Operations.Trim)),
      cloudflare_background(
        find_op(pipeline, Operations.Background),
        find_op(pipeline, Operations.Resize)
      )
    ]
    |> Enum.concat()
  end

  defp cloudflare_resize(nil) do
    []
  end

  defp cloudflare_resize(%Operations.Resize{} = r) do
    []
    |> opt("width", whole_side(r.width))
    |> opt("height", whole_side(r.height))
    |> opt_unless_default("fit", cloudflare_fit(r.fit), "scale-down")
    |> opt_unless_default("gravity", cloudflare_gravity(focal_gravity(r.gravity)), "center")
    |> opt_unless_default("dpr", r.dpr, 1)
    |> opt_unless_default("face-zoom", r.face_zoom, 0.0)
  end

  # A side in pixels, or `:auto`; `nil` for one relative to the image.
  defp whole_side(side) when is_tuple(side) do
    nil
  end

  defp whole_side(side) do
    side
  end

  # A fraction in the form that the providers read as one, with a point.
  defp decimal(number) do
    :erlang.float_to_binary(number / 1, [:compact, decimals: 5])
  end

  # Each fit under its own name. `scale-down` is Cloudflare's default,
  # so it is left out; `:contain`, which may enlarge, is written.
  defp cloudflare_fit(:contain) do
    "contain"
  end

  defp cloudflare_fit(:aspect_crop) do
    "aspect-crop"
  end

  defp cloudflare_fit(:scale_up) do
    "scale-up"
  end

  # Cloudflare's `pad` enlarges a smaller image (measured on the live CDN,
  # though its documentation says it does not), so it is `:pad`. It has no
  # pad that never enlarges, so `pad` is also the nearest `:pad_scale_down`,
  # the same for an image larger than the box, and `:pad_extract`.
  defp cloudflare_fit(fit) when fit in [:pad_scale_down, :pad_extract] do
    "pad"
  end

  defp cloudflare_fit(:cover) do
    "cover"
  end

  defp cloudflare_fit(:crop) do
    "crop"
  end

  defp cloudflare_fit(:pad) do
    "pad"
  end

  defp cloudflare_fit(:pad_extend) do
    "pad"
  end

  defp cloudflare_fit(:scale_down) do
    "scale-down"
  end

  defp cloudflare_fit(:squeeze) do
    "squeeze"
  end

  defp cloudflare_fit(_other) do
    nil
  end

  defp cloudflare_gravity({:xy, x, y}) do
    "#{unit_coordinate(x)}x#{unit_coordinate(y)}"
  end

  defp cloudflare_gravity(gravity) do
    Map.get(@cloudflare_gravities, gravity)
  end

  # `:auto` is written: without `format=auto`, Cloudflare and Cloudinary
  # (`f_auto`) keep the source's format rather than choose one from the
  # `Accept` header, and ImageKit (`f-auto`) does as its account is set.
  # Whether a JPEG is asked to be progressive or baseline at every size.
  # `nil` and image_plug's `{:above_pixels, _}` are each CDN's default.
  defp jpeg_scan(%Operations.Format{type: :baseline_jpeg}) do
    :baseline
  end

  defp jpeg_scan(%Operations.Format{type: :jpeg, progressive: true}) do
    :progressive
  end

  defp jpeg_scan(%Operations.Format{type: :jpeg, progressive: false}) do
    :baseline
  end

  defp jpeg_scan(_format) do
    nil
  end

  # Cloudflare requires a non-empty options segment. With no output format
  # it is `format=auto`, which leaves the image's size alone. A format that
  # Cloudflare cannot name, such as `:png`, is nearest to none, so it is
  # `metadata=copyright`, Cloudflare's default, which changes nothing.
  defp cloudflare_no_options(%Operations.Format{}) do
    "metadata=copyright"
  end

  defp cloudflare_no_options(_output) do
    "format=auto"
  end

  defp cloudflare_format(nil) do
    []
  end

  # Cloudflare's `jpeg` is progressive from 150x150 and `baseline-jpeg`
  # never is (measured on the live CDN), so a progressive JPEG is `jpeg`.
  defp cloudflare_format(%Operations.Format{} = f) do
    type =
      if jpeg_scan(f) == :baseline do
        :baseline_jpeg
      else
        f.type
      end

    []
    |> opt("format", cloudflare_format_atom(type))
    |> opt_unless_default("quality", f.quality, 85)
    |> opt_unless_default("metadata", f.metadata, :copyright)
  end

  defp cloudflare_format_atom(:auto) do
    "auto"
  end

  defp cloudflare_format_atom(:jpeg) do
    "jpeg"
  end

  defp cloudflare_format_atom(:baseline_jpeg) do
    "baseline-jpeg"
  end

  defp cloudflare_format_atom(:webp) do
    "webp"
  end

  defp cloudflare_format_atom(:avif) do
    "avif"
  end

  defp cloudflare_format_atom(:json) do
    "json"
  end

  # Cloudflare has no `png`. Measured on the live CDN, `format=png` is the
  # same as none: a PNG for an image with an alpha band and a JPEG for any
  # other. So no format is written for it, nor for any other it lacks.
  defp cloudflare_format_atom(_) do
    nil
  end

  defp cloudflare_adjust(nil) do
    []
  end

  defp cloudflare_adjust(%Operations.Adjust{} = adjust) do
    # Cloudflare takes brightness/contrast/saturation/gamma as raw
    # multipliers where 1.0 means "no change" (the same units as the
    # IR). Cloudinary and imgix want centred percentages — handled
    # separately in the per-provider sections below.
    a = common_adjust(adjust)

    []
    |> opt_unless_default("brightness", cloudflare_multiplier(a.brightness, 0.001), "1")
    |> opt_unless_default("contrast", cloudflare_multiplier(a.contrast, 0.001), "1")
    |> opt_unless_default("saturation", cloudflare_multiplier(a.saturation, 0), "1")
    |> opt_unless_default("gamma", cloudflare_multiplier(positive(a.gamma), 0.001), "1")
  end

  # An adjustment that image_plug read from an imgix or a Cloudinary URL has
  # the strengths of that CDN, so the percentage in the URL is
  # `(strength - 1) * 100`. These are the multipliers that the builders
  # would write as that percentage, for a URL of another CDN.
  defp common_adjust(%Operations.Adjust{method: :display_p3} = adjust) do
    %{
      adjust
      | brightness: common_brightness(adjust.brightness),
        gamma: common_gamma(adjust.gamma)
    }
  end

  defp common_adjust(%Operations.Adjust{method: :hsl} = adjust) do
    %{adjust | contrast: common_contrast(adjust.contrast)}
  end

  defp common_adjust(adjust) do
    adjust
  end

  # The inverse of `imgix_brightness/1`.
  defp common_brightness(strength) when is_number(strength) do
    1 + (bounded(strength) - 1) * 2
  end

  defp common_brightness(_strength) do
    nil
  end

  # The inverse of `imgix_gamma/1`. A strength of 0 is white and one below it
  # black, which are the largest and the smallest gamma.
  defp common_gamma(strength) when is_number(strength) and strength < 0 do
    1 / @max_multiplier
  end

  defp common_gamma(strength) when is_number(strength) do
    strength
    |> bounded()
    |> max(1 / @max_multiplier)
    |> :math.pow(-1.75)
  end

  defp common_gamma(_strength) do
    nil
  end

  # The inverse of `cloudinary_contrast/1`.
  defp common_contrast(strength) when is_number(strength) and strength >= 1 do
    1 + :math.pow(min(strength, 2) - 1, 2)
  end

  defp common_contrast(strength) when is_number(strength) do
    1 / (1 + :math.pow(1 - max(strength, 0), 2))
  end

  defp common_contrast(_strength) do
    nil
  end

  defp bounded(strength) do
    strength
    |> max(-@max_multiplier)
    |> min(@max_multiplier)
  end

  # Measured on Cloudflare's site: a multiplier above 255 is an error, and a
  # brightness, contrast or gamma of 0 changes nothing, where 0.001 gives
  # the black or the grey that 0 stands for.
  defp cloudflare_multiplier(value, least) when is_number(value) do
    value
    |> max(least)
    |> min(255)
    |> format_multiplier()
  end

  defp cloudflare_multiplier(_value, _least) do
    nil
  end

  # A gamma is a power, so one that is not above zero is no gamma.
  defp positive(value) when is_number(value) and value > 0 do
    value
  end

  defp positive(_value) do
    nil
  end

  defp cloudflare_blur_sharpen(pipeline) do
    []
    |> opt("blur", cloudflare_blur(blur_sigma(find_op(pipeline, Operations.Blur))))
    |> opt("sharpen", cloudflare_sharpen(sharpen_sigma(find_op(pipeline, Operations.Sharpen))))
  end

  # `blur=N` is a triangular kernel of radius N, a whole number up to 250,
  # which spreads as far as `Image.blur/2` by `sqrt(N * (N + 2)) / 2`.
  defp cloudflare_blur(sigma) when sigma > 0 do
    level(:math.sqrt(4 * sigma * sigma + 1) - 1, 1, 250)
  end

  defp cloudflare_blur(_sigma) do
    nil
  end

  # `sharpen=` is the sigma itself, a decimal up to 10.
  defp cloudflare_sharpen(sigma) when sigma > 0 do
    sigma
    |> min(10)
    |> format_multiplier()
  end

  defp cloudflare_sharpen(_sigma) do
    nil
  end

  # Cloudflare documents only quarter turns.
  defp cloudflare_rotate(%Operations.Rotate{angle: angle}) do
    degrees = rotation(angle)

    if degrees in [90, 180, 270] do
      opt([], "rotate", degrees)
    else
      []
    end
  end

  defp cloudflare_rotate(_rotate) do
    []
  end

  # Cloudflare trims a border it detects, or given edges as
  # `top;right;bottom;left`.
  defp cloudflare_trim(%Operations.Trim{mode: :border}) do
    opt([], "trim", "border")
  end

  defp cloudflare_trim(%Operations.Trim{mode: :explicit} = trim) do
    edges = [trim.top, trim.right, trim.bottom, trim.left]

    if Enum.all?(edges, &is_pixel/1) do
      opt([], "trim", Enum.join(edges, ";"))
    else
      []
    end
  end

  defp cloudflare_trim(_trim) do
    []
  end

  # `background` is also the padding colour of `fit=pad`, white without
  # it. The `#` is encoded: a bare one would end the URL's path.
  defp cloudflare_background(background, resize) do
    color =
      background
      |> background_color(resize)
      |> color_form()

    opt([], "background", cloudflare_color(color))
  end

  defp cloudflare_color(:transparent) do
    "transparent"
  end

  defp cloudflare_color({:hex, rgb, 255}) do
    "%23" <> rgb
  end

  # Cloudflare rejects eight hex digits. The commas are escaped, since a
  # comma divides its options.
  defp cloudflare_color({:hex, rgb, alpha}) do
    <<red::binary-size(2), green::binary-size(2), blue::binary-size(2)>> = rgb
    channels = Enum.map([red, green, blue], &String.to_integer(&1, 16))
    opacity = :erlang.float_to_binary(alpha / 255, [:compact, decimals: 3])

    "rgba(#{Enum.join(channels ++ [opacity], "%2C")})"
  end

  # The one CSS colour name Cloudflare does not know.
  defp cloudflare_color({:name, "rebeccapurple"}) do
    "%23663399"
  end

  defp cloudflare_color({:name, name}) do
    name
  end

  defp cloudflare_color(nil) do
    nil
  end

  # ─── generic opt helpers ──────────────────────────────────────────

  # A blur's or sharpen's sigma on a provider's own scale, an integer from
  # 1 to `maximum`; `nil` for none. The scales were measured on each CDN's
  # public demo images against `Image.blur/2` and `Image.sharpen/2` by the
  # same sigma, at several strengths.
  defp level(sigma, scale, maximum) when sigma > 0 do
    level = round(min(sigma, maximum / scale) * scale)
    max(level, 1)
  end

  defp level(_sigma, _scale, _maximum) do
    nil
  end

  # The sigma by which `Image.blur/2` blurs as the op does, or 0 for none.
  # It cuts off the tail of the Gaussian, so it spreads about 0.85 times as
  # far as a whole one, which is what Cloudinary and imgix blur by.
  defp blur_sigma(%Operations.Blur{mask: :full, sigma: sigma}) do
    strength(sigma) / 0.85
  end

  defp blur_sigma(%Operations.Blur{sigma: sigma}) do
    strength(sigma)
  end

  defp blur_sigma(nil) do
    0
  end

  # The sigma by which `Image.sharpen/2` sharpens about as much as the op
  # does, or 0 for none. An unsharp mask, which is what image_plug reads
  # most providers' sharpening as, has its strength in `:amount`:
  #
  # * averaged over a box, Cloudflare's `sharpen=`, it is the amount.
  #
  # * in linear light, imgix's `sharp=`, it is 2.5 times the amount.
  #
  # * as Cloudinary's `e_sharpen:`, whose amount follows from its sigma, it
  #   is the sigma.
  #
  # * otherwise it is about the amount times the reach of the Gaussian.
  defp sharpen_sigma(%Operations.Sharpen{method: :unsharp_mask, average: :box} = sharpen) do
    strength(sharpen.amount)
  end

  defp sharpen_sigma(%Operations.Sharpen{method: :unsharp_mask, light: :linear} = sharpen) do
    strength(sharpen.amount) * 2.5
  end

  defp sharpen_sigma(%Operations.Sharpen{method: :unsharp_mask} = sharpen) do
    sigma = strength(sharpen.sigma)
    amount = strength(sharpen.amount)

    if sigma > 0 and abs(amount - cloudinary_amount(sigma)) < 1.0e-6 do
      sigma
    else
      amount * min(sigma, sharpen.radius || sigma)
    end
  end

  defp sharpen_sigma(%Operations.Sharpen{sigma: sigma}) do
    strength(sigma)
  end

  defp sharpen_sigma(nil) do
    0
  end

  # The amount of the unsharp mask that is `e_sharpen:` by `sigma`.
  defp cloudinary_amount(sigma) do
    1 / (1 + 1 / (2 * :math.pi() * sigma * sigma))
  end

  # A sigma or an amount, 0 for one too small to show or not a number. The
  # cap is far above every provider's limit, and small enough to multiply.
  defp strength(value) when is_number(value) and value > 0.001 do
    min(value, 1.0e6)
  end

  defp strength(_value) do
    0
  end

  # A colour given as `#rgb`, `#rgba`, `#rrggbb` or `#rrggbbaa`, as six
  # or eight lowercase hex digits with no `#`; anything else is `nil`,
  # so a colour a provider cannot read is left out of the URL.
  defp hex_color("#" <> digits) when byte_size(digits) in [3, 4, 6, 8] do
    if String.match?(digits, ~r/\A[0-9a-fA-F]+\z/) do
      digits
      |> expand_hex()
      |> String.downcase()
    end
  end

  defp hex_color(_color) do
    nil
  end

  defp expand_hex(digits) when byte_size(digits) in [3, 4] do
    digits
    |> String.graphemes()
    |> Enum.map_join(&String.duplicate(&1, 2))
  end

  defp expand_hex(digits) do
    digits
  end

  # Whether a resize pads the image to its box.
  defp pads?(%Operations.Resize{fit: fit}) do
    fit in @pad_fits
  end

  defp pads?(_resize) do
    false
  end

  # The background colour a builder writes: the padding colour of a resize
  # that pads and has one, else the Background op's colour, else `nil`.
  defp background_color(background, resize) do
    if pads?(resize) and not is_nil(resize.background) do
      resize.background
    else
      op_color(background)
    end
  end

  defp op_color(%Operations.Background{color: color}) do
    color
  end

  defp op_color(_background) do
    nil
  end

  # A colour as `{:hex, rrggbb, alpha}` with `alpha` in `0..255`, as
  # `{:name, name}` for a colour name, as `:transparent`, or `nil` for
  # anything a provider cannot read.
  defp color_form(color) when color in [:transparent, "transparent"] do
    :transparent
  end

  defp color_form("#" <> _digits = color) do
    case hex_color(color) do
      <<rgb::binary-size(6)>> -> {:hex, rgb, 255}
      <<rgb::binary-size(6), alpha::binary-size(2)>> -> {:hex, rgb, String.to_integer(alpha, 16)}
      nil -> nil
    end
  end

  defp color_form(color) when is_binary(color) do
    if String.match?(color, ~r/\A[a-zA-Z]+\z/) do
      {:name, String.downcase(color)}
    end
  end

  defp color_form(_color) do
    nil
  end

  defp two_hex_digits(value) do
    value
    |> Integer.to_string(16)
    |> String.pad_leading(2, "0")
    |> String.downcase()
  end

  # An `[r, g, b]` colour as six lowercase hex digits; `nil` for anything
  # else.
  defp rgb_hex([red, green, blue] = rgb)
       when red in 0..255 and green in 0..255 and blue in 0..255 do
    Enum.map_join(
      rgb,
      fn channel ->
        channel
        |> Integer.to_string(16)
        |> String.pad_leading(2, "0")
        |> String.downcase()
      end
    )
  end

  defp rgb_hex(_color) do
    nil
  end

  # A rotation in degrees normalised to `0...360`, an integer when it is
  # whole; `nil` for no rotation or a value that is not a number.
  defp rotation(angle) when is_integer(angle) do
    degrees = Integer.mod(angle, 360)

    if degrees == 0 do
      nil
    else
      degrees
    end
  end

  defp rotation(angle) when is_float(angle) do
    degrees = Float.round(angle - 360 * Float.floor(angle / 360), 2)

    cond do
      degrees == 0.0 or degrees == 360.0 -> nil
      degrees == Float.round(degrees) -> trunc(degrees)
      true -> degrees
    end
  end

  defp rotation(_angle) do
    nil
  end

  # A relative gravity, `{:xy, x, y}` or `{:focal, x, y}`, outside the
  # unit square or with a coordinate that is not a number, is dropped
  # rather than written into a URL that the CDN would refuse. Integer
  # coordinates are accepted as floats.
  defp focal_gravity({form, x, y})
       when form in [:xy, :focal] and is_number(x) and is_number(y) and x >= 0 and x <= 1 and
              y >= 0 and y <= 1 do
    {form, x / 1, y / 1}
  end

  defp focal_gravity({form, _x, _y}) when form in [:xy, :focal] do
    nil
  end

  defp focal_gravity(gravity) do
    gravity
  end

  # A focal point in source pixels, which only Cloudinary takes.
  defp pixel_x({:pixel, x, y}) when is_pixel(x) and is_pixel(y) do
    x
  end

  defp pixel_x(_gravity) do
    nil
  end

  defp pixel_y({:pixel, x, y}) when is_pixel(x) and is_pixel(y) do
    y
  end

  defp pixel_y(_gravity) do
    nil
  end

  # imgix's `fp-x`/`fp-y` focal point, which the crop centres on.
  defp focal_x({:focal, x, _y}) do
    unit_coordinate(x)
  end

  defp focal_x(_gravity) do
    nil
  end

  defp focal_y({:focal, _x, y}) do
    unit_coordinate(y)
  end

  defp focal_y(_gravity) do
    nil
  end

  defp unit_coordinate(value) do
    :erlang.float_to_binary(value, [:compact, decimals: 2])
  end

  defp opt(acc, _key, nil) do
    acc
  end

  defp opt(acc, _key, false) do
    acc
  end

  defp opt(acc, key, value) do
    acc ++ ["#{key}=#{value}"]
  end

  defp opt_unless_default(acc, _key, value, default) when value == default do
    acc
  end

  defp opt_unless_default(acc, key, value, _default) do
    opt(acc, key, value)
  end

  # Cloudflare expects raw multipliers as compact numeric strings
  # (e.g. `1.4` not `1.4000`). Render integers without a decimal.
  defp format_multiplier(v) when is_number(v) do
    if v == trunc(v) do
      Integer.to_string(trunc(v))
    else
      :erlang.float_to_binary(v * 1.0, [:compact, decimals: 4])
    end
  end

  # ─── Cloudinary projection ────────────────────────────────────────

  # The `/`-separated components of one stage. Cloudinary applies one
  # `e_` effect per component, the last it reads, so the first effect is
  # written with the resize and each other one in a component of its own.
  # An effect follows the resize either way. A trim is an effect too, and
  # has to come before the resize, so its component is the first.
  defp cloudinary_components(pipeline) do
    {effect, effects} =
      pipeline
      |> cloudinary_effects()
      |> Enum.split(1)

    [
      cloudinary_trim(find_op(pipeline, Operations.Trim)),
      cloudinary_sizing(pipeline, effect)
      | Enum.map(effects, &[&1])
    ]
    |> Enum.reject(&Enum.empty?/1)
    |> append_to_first(cloudinary_format(pipeline.output))
  end

  defp cloudinary_sizing(pipeline, effect) do
    resize = find_op(pipeline, Operations.Resize)

    [
      cloudinary_resize(resize),
      effect,
      cloudinary_rotate(find_op(pipeline, Operations.Rotate)),
      cloudinary_background(find_op(pipeline, Operations.Background), resize)
    ]
    |> Enum.concat()
  end

  defp cloudinary_effects(pipeline) do
    [
      cloudinary_adjust_effects(find_op(pipeline, Operations.Adjust)),
      cloudinary_blur_sharpen(pipeline),
      cloudinary_vignette(find_op(pipeline, Operations.Vignette))
    ]
    |> Enum.concat()
  end

  defp append_to_first([], options) do
    [options]
  end

  defp append_to_first([first | rest], options) do
    [first ++ options | rest]
  end

  # A strength of 0 is a vignette with a sharp edge, not none.
  defp cloudinary_vignette(%Operations.Vignette{strength: strength})
       when is_number(strength) and strength >= 0 do
    ["e_vignette:#{round(min(strength, 1) * 100)}"]
  end

  defp cloudinary_vignette(_vignette) do
    []
  end

  # Cloudinary's degrees are whole. A `.` separates turns made one after the
  # other, so `a_22.5` turns by 22 and then by 5.
  defp cloudinary_rotate(%Operations.Rotate{angle: angle}) when is_number(angle) do
    degrees = rotation(angle) || 0
    cl_opt([], "a", rotation(round(degrees)))
  end

  defp cloudinary_rotate(_rotate) do
    []
  end

  # Cloudinary has no fit that never scales and keeps the box, so a
  # `:pad_extract` is written as two stages that do: a `c_crop` to the
  # box, which cuts where the image is larger, by the gravity, then a centred
  # `c_mpad`, which pads where it is smaller. The crop's stage keeps the stage's other
  # ops; a rotation after the resize follows the pad.
  defp cloudinary_pad_extract(pipeline) do
    background = find_op(pipeline, Operations.Background)

    ops =
      pipeline.operations
      |> Enum.map(&without_box/1)
      |> split_stages()
      |> Enum.flat_map(&pad_extract_stages(&1, background))
      |> Enum.intersperse([%Operations.Stage{}])
      |> Enum.concat()

    %{pipeline | operations: ops}
  end

  defp pad_extract_stages(stage, background) do
    case Enum.find(stage, &match?(%Operations.Resize{fit: :pad_extract}, &1)) do
      %Operations.Resize{width: width, height: height} = resize
      when not is_nil(width) or not is_nil(height) ->
        rotate = rotation_after_resize(%Pipeline{operations: stage})

        crop = %{
          resize
          | fit: :extract,
            width: cut_side(width),
            height: cut_side(height),
            gravity: cut_placement(resize),
            x_position: {:center, 0},
            y_position: {:center, 0},
            background: nil
        }

        pad = %{
          resize
          | fit: :pad_unscaled,
            width: padded_side(width),
            height: padded_side(height),
            gravity: :center,
            background: background_color(background, resize)
        }

        rest = stage -- [resize, rotate]

        Enum.reject([[crop | rest], [pad], List.wrap(rotate)], &Enum.empty?/1)

      _other ->
        [stage]
    end
  end

  # ImageKit cuts a section short where it runs past the right or bottom
  # edge, and so does a `c_crop` placed by its corner. One placed by its
  # centre is moved back into the image instead, so the corner is written.
  defp cut_placement(%Operations.Resize{gravity: {:crop_center, x, y}} = resize)
       when is_pixel(x) and is_pixel(y) do
    case {cut_corner(x, resize.width, resize), cut_corner(y, resize.height, resize)} do
      {left, top} when is_integer(left) and is_integer(top) -> {:crop_offset, left, top}
      _relative_or_none -> :center
    end
  end

  defp cut_placement(%Operations.Resize{gravity: gravity}) do
    gravity
  end

  defp cut_corner(centre, side, resize) when is_number(side) do
    max(centre - div(scaled_side(side, resize), 2), 0)
  end

  defp cut_corner(_centre, _side, _resize) do
    nil
  end

  # A side in device pixels.
  defp scaled_side(side, resize) do
    side
    |> min(@longest_side)
    |> Kernel.*(density(resize))
    |> round()
    |> max(1)
  end

  defp density(%Operations.Resize{dpr: dpr}) when is_number(dpr) and dpr > 0 do
    min(dpr, @max_multiplier)
  end

  defp density(_resize) do
    1
  end

  # A relative side is one of the original for the crop, which cannot cut
  # more than there is, and one of the cut image for the pad.
  defp cut_side({:relative, fraction, rounding}) do
    {:relative, min(fraction, 1), rounding}
  end

  defp cut_side(side) do
    side
  end

  defp padded_side({:relative, fraction, rounding}) do
    {:relative, max(fraction, 1), rounding}
  end

  defp padded_side(side) do
    side
  end

  # Cloudinary turns an image upright from its EXIF orientation unless
  # told `a_ignore`, which is orientation 1; it has no form for the other
  # orientations. The step stands alone, ahead of the others, so it does
  # not change which step a rotation is in.
  defp cloudinary_orientation(%Operations.Orientation{value: 1}) do
    "a_ignore"
  end

  defp cloudinary_orientation(_orientation) do
    ""
  end

  # `b_` is also the padding colour of `c_pad`, `c_lpad` and `c_mpad`.
  # Without it Cloudinary pads with transparency, so a pad with no colour
  # is written `b_white`, the padding every other provider draws.
  defp cloudinary_background(background, resize) do
    color = background_color(background, resize)

    if pads?(resize) and is_nil(color) do
      ["b_white"]
    else
      cl_opt([], "b", cloudinary_color(color_form(color)))
    end
  end

  # Cloudinary pads with transparency by default, so `:transparent` is
  # written as no colour.
  defp cloudinary_color({:hex, rgb, 255}) do
    "rgb:" <> rgb
  end

  defp cloudinary_color({:hex, rgb, alpha}) do
    "rgb:" <> rgb <> two_hex_digits(alpha)
  end

  defp cloudinary_color({:name, name}) do
    name
  end

  defp cloudinary_color(_transparent) do
    nil
  end

  # Cloudinary's `e_trim` takes a tolerance in `0..100`, a trim threshold
  # of `div(tolerance * 255, 100)`, so the threshold is written as the
  # smallest tolerance that reaches it. Its colour is bare hex.
  defp cloudinary_trim(%Operations.Trim{mode: :border, threshold: threshold, color: color})
       when is_integer(threshold) and threshold >= 0 do
    tolerance = min(div(threshold * 100 + 254, 255), 100)

    case rgb_hex(color) do
      nil -> ["e_trim:#{tolerance}"]
      hex -> ["e_trim:#{tolerance}:#{hex}"]
    end
  end

  defp cloudinary_trim(_trim) do
    []
  end

  defp cloudinary_resize(nil) do
    []
  end

  defp cloudinary_resize(%Operations.Resize{} = resize) do
    sized = cloudinary_sides(resize)
    r = %{sized | gravity: cloudinary_placement(sized)}
    {gravity, {x, y}} = cloudinary_gravity_and_point(r)

    []
    |> cl_opt("w", cloudinary_side(r.width))
    |> cl_opt("h", cloudinary_side(r.height))
    |> cl_opt_unless_default("dpr", r.dpr, 1)
    |> cl_opt("c", cloudinary_crop(r))
    |> cl_opt_unless_default("g", gravity, "center")
    |> cl_opt("x", x)
    |> cl_opt("y", y)
    # `z_<float>` is only valid in Cloudinary's URL grammar when
    # paired with `g_face` — emitting `z_` alone causes the parser
    # to treat the rest of the path as malformed and return
    # `source_not_found`. Gate on gravity to avoid that.
    |> cl_opt_unless_default("z", cloudinary_face_zoom(r.gravity, r.face_zoom), nil)
  end

  defp cloudinary_gravity_and_point(%Operations.Resize{gravity: :face} = resize) do
    resize
    |> Map.get(:face_fallback, :center)
    |> cloudinary_face(relative_sides?(resize))
  end

  defp cloudinary_gravity_and_point(resize) do
    {cloudinary_gravity(resize.gravity), cloudinary_point(resize, relative_sides?(resize))}
  end

  # Where no face is found, `g_face` falls back to north and `g_face:<g>` to
  # `<g>`. Measured on the live CDN: `center`, `auto` and `xy_center` are
  # taken, and any other, such as `south`, is a 400, so it is the centre.
  defp cloudinary_face(:north, _relative?) do
    {"face", {nil, nil}}
  end

  defp cloudinary_face(:auto, _relative?) do
    {"face:auto", {nil, nil}}
  end

  defp cloudinary_face({:pixel, x, y}, false) when is_pixel(x) and is_pixel(y) do
    {"face:xy_center", {x, y}}
  end

  defp cloudinary_face(_fallback, _relative?) do
    {"face:center", {nil, nil}}
  end

  # Cloudinary reads both sides as fractions when one is, so of a fraction
  # and a size in pixels the fraction is left out.
  defp cloudinary_sides(%Operations.Resize{width: width, height: height} = resize) do
    case {fraction_or_pixels(width), fraction_or_pixels(height)} do
      {{:relative, _, _}, height} when is_number(height) -> %{resize | width: nil}
      {width, {:relative, _, _}} when is_number(width) -> %{resize | height: nil}
      {width, height} -> %{resize | width: width, height: height}
    end
  end

  defp fraction_or_pixels({:relative, fraction, _rounding} = side)
       when is_number(fraction) and fraction > 0 do
    side
  end

  defp fraction_or_pixels(side) do
    whole_side(side)
  end

  defp relative_sides?(%Operations.Resize{width: width, height: height}) do
    is_tuple(width) or is_tuple(height)
  end

  # A size with a point is a fraction, so one in pixels is a whole number.
  # A fraction below 0.01 is the whole side.
  defp cloudinary_side({:relative, fraction, _rounding}) do
    fraction
    |> max(0.01)
    |> min(@max_multiplier)
    |> decimal()
  end

  defp cloudinary_side(side) when is_float(side) do
    side
    |> round()
    |> max(1)
  end

  defp cloudinary_side(side) do
    side
  end

  # `x_` and `y_`: a point to crop around, the corner of a crop, or the
  # offset of a padded image. Measured on the live CDN: they are fractions
  # when the sides are and pixels when the sides are, and one of the other
  # kind is an error or another picture.
  defp cloudinary_point(%Operations.Resize{gravity: {:pixel, _x, _y} = gravity}, false) do
    {pixel_x(gravity), pixel_y(gravity)}
  end

  defp cloudinary_point(%Operations.Resize{gravity: {:focal, x, y}}, true) do
    {decimal(unit(x)), decimal(unit(y))}
  end

  defp cloudinary_point(
         %Operations.Resize{fit: :extract, gravity: {:crop_offset, _, _} = gravity},
         false
       ) do
    {crop_coordinate(gravity, :crop_offset, 0), crop_coordinate(gravity, :crop_offset, 1)}
  end

  defp cloudinary_point(%Operations.Resize{fit: :extract, gravity: {:crop_offset, x, y}}, true) do
    point = {cloudinary_offset(x, true), cloudinary_offset(y, true)}

    if is_nil(elem(point, 0)) or is_nil(elem(point, 1)) do
      {nil, nil}
    else
      point
    end
  end

  defp cloudinary_point(
         %Operations.Resize{fit: fit, x_position: x_position, y_position: y_position},
         relative?
       )
       when fit in [:pad, :pad_scale_down, :pad_unscaled] do
    {pad_offset(x_position, relative?), pad_offset(y_position, relative?)}
  end

  # The offsets of an `:extract` move its box from where the gravity puts it.
  # Measured on the live CDN: with a negative one, the box is at the top left
  # whatever the gravity, so that is the only place one is written.
  defp cloudinary_point(
         %Operations.Resize{fit: :extract, x_position: x_position, y_position: y_position},
         relative?
       ) do
    point = {pad_offset(x_position, relative?), pad_offset(y_position, relative?)}

    if negative_offset?(point) and
         not match?({{:start, _}, {:start, _}}, {x_position, y_position}) do
      {nil, nil}
    else
      point
    end
  end

  defp cloudinary_point(_resize, _relative?) do
    {nil, nil}
  end

  defp pad_offset({_align, offset}, relative?) do
    case cloudinary_offset(offset, relative?) do
      none when none in [0, "0.0", "-0.0"] -> nil
      written -> written
    end
  end

  defp pad_offset(_position, _relative?) do
    nil
  end

  defp negative_offset?({x, y}) do
    Enum.any?([x, y], &negative_offset?/1)
  end

  defp negative_offset?(offset) when is_number(offset) do
    offset < 0
  end

  defp negative_offset?(offset) when is_binary(offset) do
    String.starts_with?(offset, "-")
  end

  defp negative_offset?(_offset) do
    false
  end

  defp cloudinary_offset({:relative, fraction}, true) when is_number(fraction) do
    decimal(bounded(fraction))
  end

  defp cloudinary_offset(0, true) do
    0
  end

  defp cloudinary_offset(pixels, false) when is_integer(pixels) do
    pixels
  end

  defp cloudinary_offset(_offset, _relative?) do
    nil
  end

  defp unit(coordinate) do
    coordinate
    |> max(0)
    |> min(1)
  end

  # Cloudinary answers 400 to a gravity that looks at the image, or names a
  # point in it, unless the fit crops to a size. No other fit cuts anything
  # for the gravity to choose, so it is left out. A compass gravity places
  # the image in a pad too, and is accepted with every fit.
  defp cloudinary_placement(%Operations.Resize{
         fit: fit,
         width: width,
         height: height,
         gravity: gravity
       })
       when fit in @cloudinary_crops and (not is_nil(width) or not is_nil(height)) do
    same_kind(gravity, is_tuple(width) or is_tuple(height))
  end

  defp cloudinary_placement(%Operations.Resize{gravity: gravity})
       when gravity in [:auto, :face] do
    :center
  end

  defp cloudinary_placement(%Operations.Resize{gravity: {form, _x, _y}})
       when form in [:pixel, :focal] do
    :center
  end

  defp cloudinary_placement(%Operations.Resize{gravity: gravity}) do
    gravity
  end

  # A point in pixels says nothing with relative sides, and a relative one
  # nothing with sides in pixels.
  defp same_kind({:pixel, _x, _y}, true) do
    :center
  end

  defp same_kind({:focal, x, y}, relative?)
       when not relative? or not is_number(x) or not is_number(y) do
    :center
  end

  defp same_kind(gravity, _relative?) do
    gravity
  end

  defp cloudinary_face_zoom(:face, z) when is_number(z) and z > 0.0 do
    :erlang.float_to_binary(min(z, 1) * 1.0, [:compact, decimals: 4])
  end

  defp cloudinary_face_zoom(_gravity, _z) do
    nil
  end

  # Cloudinary's default is `c_scale`, which stretches to both
  # dimensions, so `:contain` is written as `c_fit`; with one dimension
  # they are the same and neither is written.
  defp cloudinary_crop(%Operations.Resize{fit: :contain, width: width, height: height})
       when is_nil(width) or is_nil(height) do
    nil
  end

  defp cloudinary_crop(%Operations.Resize{fit: fit}) do
    cloudinary_fit(fit)
  end

  # `c_crop` cuts a region out of the original, so it is `:extract`;
  # `c_lfill` is the fill that never enlarges, `:crop`, and the nearest
  # to `:aspect_crop`. A fit Cloudinary cannot express is written as
  # `c_fit`, since leaving it out would stretch to `c_scale`.
  defp cloudinary_fit(:cover) do
    "fill"
  end

  defp cloudinary_fit(:crop) do
    "lfill"
  end

  defp cloudinary_fit(:aspect_crop) do
    "lfill"
  end

  defp cloudinary_fit(:extract) do
    "crop"
  end

  defp cloudinary_fit(:pad) do
    "pad"
  end

  defp cloudinary_fit(:pad_extend) do
    "pad"
  end

  defp cloudinary_fit(:pad_scale_down) do
    "lpad"
  end

  # `c_mpad` pads a smaller image unscaled, as `:pad_extract` does, but
  # grows the canvas for a larger one rather than cut it.
  defp cloudinary_fit(fit) when fit in [:pad_unscaled, :pad_extract] do
    "mpad"
  end

  defp cloudinary_fit(:scale_up) do
    "mfit"
  end

  defp cloudinary_fit(:scale_down) do
    "limit"
  end

  defp cloudinary_fit(:squeeze) do
    "scale"
  end

  defp cloudinary_fit(_contain) do
    "fit"
  end

  defp cloudinary_gravity(:center) do
    "center"
  end

  defp cloudinary_gravity(:auto) do
    "auto"
  end

  defp cloudinary_gravity(:face) do
    "face"
  end

  defp cloudinary_gravity(:north) do
    "north"
  end

  defp cloudinary_gravity(:north_east) do
    "north_east"
  end

  defp cloudinary_gravity(:north_west) do
    "north_west"
  end

  defp cloudinary_gravity(:south) do
    "south"
  end

  defp cloudinary_gravity(:south_east) do
    "south_east"
  end

  defp cloudinary_gravity(:south_west) do
    "south_west"
  end

  defp cloudinary_gravity(:east) do
    "east"
  end

  defp cloudinary_gravity(:west) do
    "west"
  end

  defp cloudinary_gravity({:pixel, x, y}) when is_pixel(x) and is_pixel(y) do
    "xy_center"
  end

  defp cloudinary_gravity({:focal, _x, _y}) do
    "xy_center"
  end

  defp cloudinary_gravity(_) do
    nil
  end

  defp cloudinary_format(nil) do
    []
  end

  defp cloudinary_format(%Operations.Format{} = f) do
    []
    |> cl_opt("f", cloudinary_format_atom(f.type))
    |> cl_opt_unless_default("q", f.quality, 85)
    |> cl_opt("fl", cloudinary_scan(jpeg_scan(f) || cloudinary_default_scan(f)))
  end

  defp cloudinary_scan(:progressive) do
    "progressive"
  end

  defp cloudinary_scan(:baseline) do
    "progressive:none"
  end

  defp cloudinary_scan(_default) do
    nil
  end

  # Measured on the live CDN: a JPEG is progressive above 13,000 pixels,
  # unless a `q_` number is written, which makes it baseline at any size.
  # A JPEG asked to be progressive above a size is then nearest to one
  # that always is.
  defp cloudinary_default_scan(%Operations.Format{
         type: :jpeg,
         progressive: {:above_pixels, _limit},
         quality: quality
       })
       when is_integer(quality) and quality != 85 do
    :progressive
  end

  defp cloudinary_default_scan(_format) do
    nil
  end

  defp cloudinary_format_atom(:auto) do
    "auto"
  end

  defp cloudinary_format_atom(type) when type in [:jpeg, :baseline_jpeg] do
    "jpg"
  end

  defp cloudinary_format_atom(:png) do
    "png"
  end

  defp cloudinary_format_atom(:webp) do
    "webp"
  end

  defp cloudinary_format_atom(:avif) do
    "avif"
  end

  defp cloudinary_format_atom(:jxl) do
    "jxl"
  end

  defp cloudinary_format_atom(_) do
    nil
  end

  defp cloudinary_adjust_effects(nil) do
    []
  end

  # Cloudinary's own strengths, in the order image_plug applies them. The
  # live CDN goes on past the documented 100 for the first two.
  defp cloudinary_adjust_effects(%Operations.Adjust{method: :hsl} = a) do
    []
    |> Kernel.++(cloudinary_effect("brightness", centered_percent(a.brightness, -99..1_000_000)))
    |> Kernel.++(
      cloudinary_effect("saturation", centered_percent(a.saturation, -1_000_000..1_000_000))
    )
    |> Kernel.++(cloudinary_effect("contrast", centered_percent(a.contrast, -100..100)))
    |> Kernel.++(cloudinary_effect("gamma", centered_percent(a.gamma, -50..150)))
  end

  defp cloudinary_adjust_effects(%Operations.Adjust{} = adjust) do
    a = common_adjust(adjust)

    []
    |> Kernel.++(cloudinary_effect("brightness", centered_percent(a.brightness, -99..100)))
    |> Kernel.++(cloudinary_effect("contrast", cloudinary_contrast(a.contrast)))
    |> Kernel.++(cloudinary_saturation(a.saturation))
    |> Kernel.++(cloudinary_effect("gamma", centered_percent(positive(a.gamma), -50..150)))
  end

  # Measured on the live CDNs: `e_grayscale` weights the channels by how bright
  # they look, as the other CDNs do, though it weights the stored values where
  # Cloudflare weights linear light. `e_saturation:-100` is the grey halfway
  # between the largest and the smallest channel, far from all of them.
  defp cloudinary_saturation(saturation) when is_number(saturation) and saturation <= 0 do
    ["e_grayscale"]
  end

  defp cloudinary_saturation(saturation) do
    cloudinary_effect("saturation", centered_percent(saturation, -100..100))
  end

  # A multiplier as a percentage either side of `1.0`, which is `nil`, in
  # the range the provider documents. Cloudinary answers 400 to an
  # `e_brightness` below its -99.
  defp centered_percent(value, least..most//_) when is_number(value) and value != 1 do
    in_range =
      value
      |> max(1 + least / 100)
      |> min(1 + most / 100)

    round((in_range - 1) * 100)
  end

  defp centered_percent(_value, _range) do
    nil
  end

  # Cloudinary's `e_contrast` is a curve and no percentage: measured on its
  # demo images, `e_contrast:N` is about a contrast of `1 + (N / 100) ** 2`
  # above zero and of `1 / (1 + (N / 100) ** 2)` below, so it stops at 2 and
  # at 0.5.
  defp cloudinary_contrast(contrast) when is_number(contrast) and contrast > 1 do
    round(:math.sqrt(min(contrast, 2) - 1) * 100)
  end

  defp cloudinary_contrast(contrast) when is_number(contrast) and contrast < 1 do
    round(:math.sqrt(1 / max(contrast, 0.5) - 1) * -100)
  end

  defp cloudinary_contrast(_contrast) do
    nil
  end

  defp cloudinary_blur_sharpen(pipeline) do
    blur = level(blur_sigma(find_op(pipeline, Operations.Blur)), 85, 2000)

    cloudinary_effect("blur", blur) ++ cloudinary_sharpen(find_op(pipeline, Operations.Sharpen))
  end

  # An `e_sharpen` with no level is a mask of its own, not one of the levels.
  defp cloudinary_sharpen(%Operations.Sharpen{
         method: :unsharp_mask,
         average: :gaussian,
         light: :encoded,
         sigma: 1.5,
         amount: 1.0,
         threshold: 0.025
       }) do
    ["e_sharpen"]
  end

  defp cloudinary_sharpen(sharpen) do
    cloudinary_effect("sharpen", level(sharpen_sigma(sharpen), 100, 2000))
  end

  defp cloudinary_effect(_name, nil) do
    []
  end

  defp cloudinary_effect(name, level) do
    ["e_#{name}:#{level}"]
  end

  defp cl_opt(acc, _key, nil) do
    acc
  end

  defp cl_opt(acc, key, value) do
    acc ++ ["#{key}_#{value}"]
  end

  defp cl_opt_unless_default(acc, _key, value, default) when value == default do
    acc
  end

  defp cl_opt_unless_default(acc, key, value, _default) do
    cl_opt(acc, key, value)
  end

  # ─── imgix projection ─────────────────────────────────────────────

  # An absolute source is an imgix Web Proxy path.
  defp imgix_source({path, query}) do
    if absolute?(path) do
      {escape_absolute(path, query), ""}
    else
      {path, query}
    end
  end

  # The source's own query followed by the transform, which wins where
  # both have a parameter.
  defp imgix_query(params, source_query) do
    written = Enum.map(params, fn {key, _value} -> to_string(key) end)

    source_query
    |> String.split("&", trim: true)
    |> Enum.reject(&(query_key(&1) in written))
    |> Enum.concat(encoded_params(params))
    |> Enum.join("&")
  end

  defp query_key(param) do
    param
    |> String.split("=", parts: 2)
    |> hd()
    |> URI.decode_www_form()
  end

  defp encoded_params([]) do
    []
  end

  defp encoded_params(params) do
    [URI.encode_query(params)]
  end

  defp imgix_options(pipeline) do
    [
      imgix_resize(find_op(pipeline, Operations.Resize)),
      imgix_format(pipeline.output),
      imgix_adjust(find_op(pipeline, Operations.Adjust)),
      imgix_blur_sharpen(pipeline),
      imgix_orientation(find_op(pipeline, Operations.Orientation)),
      imgix_rotate(find_op(pipeline, Operations.Rotate)),
      imgix_trim(find_op(pipeline, Operations.Trim)),
      imgix_background(find_op(pipeline, Operations.Background)),
      imgix_fill(find_op(pipeline, Operations.Background), find_op(pipeline, Operations.Resize)),
      imgix_tint(
        find_op(pipeline, Operations.Tint) || adjust_tint(find_op(pipeline, Operations.Adjust))
      )
    ]
    |> Enum.concat()
  end

  # imgix's `monochrome=<hex>` is the closest analog to a tint
  # op — it produces a luminance-tinted monochrome. Its strength is the
  # alpha of `AARRGGBB` (measured on the live CDN: `00` is no tint and
  # `FF` the same as no alpha).
  defp imgix_tint(%Operations.Tint{color: color} = tint) do
    rgb = rgb_hex(color)
    alpha = tint_alpha(Map.get(tint, :strength))

    if is_binary(rgb) and alpha > 0 do
      qs([], "monochrome", imgix_color({:hex, rgb, alpha}))
    else
      []
    end
  end

  defp imgix_tint(_tint) do
    []
  end

  defp tint_alpha(strength) when is_number(strength) do
    strength
    |> max(0)
    |> min(1)
    |> Kernel.*(255)
    |> round()
  end

  defp tint_alpha(_strength) do
    255
  end

  # image_plug's normaliser moves an imgix tint into the adjustment of its
  # stage.
  defp adjust_tint(%Operations.Adjust{} = adjust) do
    Map.get(adjust, :tint)
  end

  defp adjust_tint(_adjust) do
    nil
  end

  defp imgix_resize(nil) do
    []
  end

  defp imgix_resize(%Operations.Resize{} = r) do
    gravity = focal_gravity(r.gravity)
    fallback = imgix_face_fallback(r)

    []
    |> qs("w", imgix_side(r.width))
    |> qs("h", imgix_side(r.height))
    |> qs_unless_default("dpr", r.dpr, 1)
    |> qs_unless_default("fit", imgix_fit(r.fit), "clip")
    |> qs("crop", imgix_crops(gravity, fallback))
    |> qs("fp-x", focal_x(fallback || gravity))
    |> qs("fp-y", focal_y(fallback || gravity))
  end

  # Where no face is found, imgix crops by the rest of the `crop` list
  # (measured on the live CDN), so `crop=faces,top` falls back to the top.
  defp imgix_face_fallback(%Operations.Resize{gravity: :face} = resize) do
    resize
    |> Map.get(:face_fallback, :center)
    |> focal_gravity()
  end

  defp imgix_face_fallback(_resize) do
    nil
  end

  defp imgix_crops(:face, fallback) when fallback != :face do
    Enum.join(["faces" | List.wrap(imgix_crop(fallback))], ",")
  end

  defp imgix_crops(gravity, _fallback) do
    imgix_crop(gravity)
  end

  # A side of 1 is the whole of the image's and one above it is in pixels.
  defp imgix_side({:relative, fraction, _rounding}) when is_number(fraction) and fraction > 0 do
    part_of_side(fraction, 1)
  end

  defp imgix_side(side) do
    whole_side(side)
  end

  # Below the smallest of these the live CDNs give the whole side, or none.
  defp part_of_side(fraction, most) do
    fraction
    |> max(0.001)
    |> min(most)
    |> decimal()
  end

  defp imgix_fit(:contain) do
    "clip"
  end

  defp imgix_fit(:cover) do
    "crop"
  end

  # imgix's `fit=min` crops to the aspect ratio without enlarging. It is
  # `:aspect_crop`, and the nearest to `:crop`, which `fit=crop` would
  # enlarge.
  defp imgix_fit(:crop) do
    "min"
  end

  defp imgix_fit(:aspect_crop) do
    "min"
  end

  defp imgix_fit(:pad) do
    "fill"
  end

  defp imgix_fit(:pad_extend) do
    "clamp"
  end

  # `fillmax` is also the nearest `:pad_extract`: it pads a smaller image
  # unscaled, but scales a larger one down rather than cut it.
  defp imgix_fit(fit) when fit in [:pad_scale_down, :pad_extract] do
    "fillmax"
  end

  defp imgix_fit(:scale_down) do
    "max"
  end

  defp imgix_fit(:squeeze) do
    "scale"
  end

  defp imgix_fit(_) do
    nil
  end

  defp imgix_crop(:center) do
    nil
  end

  defp imgix_crop(:north) do
    "top"
  end

  defp imgix_crop(:south) do
    "bottom"
  end

  defp imgix_crop(:east) do
    "right"
  end

  defp imgix_crop(:west) do
    "left"
  end

  defp imgix_crop(:north_east) do
    "top,right"
  end

  defp imgix_crop(:north_west) do
    "top,left"
  end

  defp imgix_crop(:south_east) do
    "bottom,right"
  end

  defp imgix_crop(:south_west) do
    "bottom,left"
  end

  defp imgix_crop(:face) do
    "faces"
  end

  defp imgix_crop(:auto) do
    "entropy"
  end

  defp imgix_crop({:focal, _, _}) do
    "focalpoint"
  end

  defp imgix_crop(_) do
    nil
  end

  defp imgix_format(nil) do
    []
  end

  defp imgix_format(%Operations.Format{type: :auto, quality: q}) do
    qs_unless_default([{"auto", "format,compress"}], "q", q, 75)
  end

  # imgix's `pjpg` is progressive at any size. It has no JPEG that never
  # is: `jpg` is progressive above 128x128 (measured on the live CDN), so it
  # is the nearest baseline one.
  defp imgix_format(%Operations.Format{} = f) do
    type =
      if jpeg_scan(f) == :progressive do
        :progressive_jpeg
      else
        f.type
      end

    []
    |> qs("fm", imgix_format_atom(type))
    |> qs_unless_default("q", f.quality, 75)
  end

  defp imgix_format_atom(type) when type in [:jpeg, :baseline_jpeg] do
    "jpg"
  end

  defp imgix_format_atom(:progressive_jpeg) do
    "pjpg"
  end

  defp imgix_format_atom(:png) do
    "png"
  end

  defp imgix_format_atom(:webp) do
    "webp"
  end

  defp imgix_format_atom(:avif) do
    "avif"
  end

  defp imgix_format_atom(:jxl) do
    "jxl"
  end

  defp imgix_format_atom(_) do
    nil
  end

  defp imgix_adjust(nil) do
    []
  end

  # imgix's own strengths. The live CDN reads decimals, and goes on past the
  # documented -100 and 100.
  defp imgix_adjust(%Operations.Adjust{method: :display_p3} = a) do
    []
    |> qs("bri", exact_percent(a.brightness))
    |> qs("con", exact_percent(a.contrast))
    |> qs("sat", exact_percent(a.saturation))
    |> qs("gam", exact_percent(a.gamma))
  end

  defp imgix_adjust(%Operations.Adjust{} = adjust) do
    a = common_adjust(adjust)

    []
    |> qs("bri", imgix_brightness(a.brightness))
    |> qs("con", centered_percent(a.contrast, -100..100))
    |> qs("sat", centered_percent(a.saturation, -100..100))
    |> qs("gam", imgix_gamma(a.gamma))
  end

  defp exact_percent(strength) when is_number(strength) and strength != 1 do
    percent = (bounded(strength) - 1) * 100.0

    percent
    |> Float.round(4)
    |> format_multiplier()
  end

  defp exact_percent(_strength) do
    nil
  end

  # imgix's `bri` adds to each value where a brightness multiplies it:
  # measured on its demo images, `bri=N` adds N percent of full scale. Half
  # the percentage is the same as the multiplier at mid-grey.
  defp imgix_brightness(brightness) when is_number(brightness) and brightness != 1 do
    in_range =
      brightness
      |> max(-1)
      |> min(3)

    round((in_range - 1) * 50)
  end

  defp imgix_brightness(_brightness) do
    nil
  end

  # imgix's `gam` runs the other way to a gamma, a higher one darkening,
  # and is no percentage: measured on its demo images, `gam=N` raises each
  # value to the power `(1 + N / 100) ** 1.75`, where a gamma of `g` raises
  # it to `1 / g`.
  defp imgix_gamma(gamma) when is_number(gamma) and gamma > 0 and gamma != 1 do
    level = round((:math.pow(min(gamma, @max_multiplier), -1 / 1.75) - 1) * 100)

    level
    |> max(-100)
    |> min(100)
  end

  defp imgix_gamma(_gamma) do
    nil
  end

  defp imgix_blur_sharpen(pipeline) do
    []
    |> qs("blur", imgix_blur(find_op(pipeline, Operations.Blur)))
    |> qs("sharp", imgix_sharpen(find_op(pipeline, Operations.Sharpen)))
  end

  # imgix's mask reaches at most 400 pixels, so a `blur` of many hundreds
  # spreads less than a whole Gaussian of its sigma, and image_plug reads it
  # as the sigma it spreads by. The level is the one nearest to that.
  defp imgix_blur(%Operations.Blur{mask: :full, light: :linear, sigma: sigma})
       when is_number(sigma) and sigma > 50 do
    spread = strength(sigma)
    Enum.min_by(500..2000, &abs(imgix_spread(&1 / 10) - spread))
  end

  defp imgix_blur(blur) do
    level(blur_sigma(blur), 8.5, 2000)
  end

  # The standard deviation of a Gaussian of `sigma` cut off at 400 pixels.
  defp imgix_spread(sigma) do
    reach = 400 / sigma
    density = :math.exp(-reach * reach / 2) / :math.sqrt(2 * :math.pi())
    sigma * :math.sqrt(1 - 2 * reach * density / :math.erf(reach / :math.sqrt(2)))
  end

  # `sharp` is documented up to 100, though imgix goes on past it, so one
  # read from an imgix URL is written as it was.
  defp imgix_sharpen(%Operations.Sharpen{method: :unsharp_mask, light: :linear} = sharpen) do
    level(sharpen_sigma(sharpen), 20, 50_000)
  end

  defp imgix_sharpen(sharpen) do
    level(sharpen_sigma(sharpen), 20, 100)
  end

  # imgix's `orient` replaces the EXIF orientation the image is turned
  # upright from, so it turns the frame, where `rot` keeps it.
  defp imgix_orientation(%Operations.Orientation{value: value}) when value in 1..8 do
    qs([], "orient", value)
  end

  defp imgix_orientation(_orientation) do
    []
  end

  # imgix's `rot` turns counter-clockwise, and zooms so the rotated
  # image fills the frame, so a clockwise angle is written as its
  # complement.
  defp imgix_rotate(%Operations.Rotate{angle: angle}) when is_number(angle) do
    qs([], "rot", rotation(-angle))
  end

  defp imgix_rotate(_rotate) do
    []
  end

  # imgix trims at a fixed threshold, by the colour it detects
  # (`trim=auto`) or by one it is given (`trim=color&trimcolor=`).
  defp imgix_trim(%Operations.Trim{mode: :border, color: color}) do
    case rgb_hex(color) do
      nil -> qs([], "trim", "auto")
      hex -> [{"trim", "color"}, {"trimcolor", hex}]
    end
  end

  defp imgix_trim(_trim) do
    []
  end

  defp imgix_background(background) do
    color =
      background
      |> op_color()
      |> color_form()

    qs([], "bg", imgix_color(color))
  end

  # imgix pads `fit=fill` and `fit=fillmax` with `fill-color`, else with
  # `bg`, else, given `fill=solid`, with transparency. With none of them
  # it does not pad at all, so a pad with no colour is written in white.
  defp imgix_fill(background, resize) do
    if pads?(resize) and imgix_fit(resize.fit) in ["fill", "fillmax"] do
      imgix_fill_color(color_form(resize.background), color_form(op_color(background)))
    else
      []
    end
  end

  defp imgix_fill_color(nil, nil) do
    [{"fill", "solid"}, {"fill-color", "FFFFFF"}]
  end

  defp imgix_fill_color(nil, _background) do
    []
  end

  defp imgix_fill_color(:transparent, nil) do
    [{"fill", "solid"}]
  end

  defp imgix_fill_color(:transparent, _background) do
    [{"fill", "solid"}, {"fill-color", "00000000"}]
  end

  defp imgix_fill_color(color, _background) do
    [{"fill", "solid"}, {"fill-color", imgix_color(color)}]
  end

  # imgix hex puts the alpha first: `AARRGGBB`.
  defp imgix_color({:hex, rgb, 255}) do
    rgb
  end

  defp imgix_color({:hex, rgb, alpha}) do
    two_hex_digits(alpha) <> rgb
  end

  defp imgix_color({:name, name}) do
    name
  end

  defp imgix_color(_transparent) do
    nil
  end

  defp qs(acc, _key, nil) do
    acc
  end

  defp qs(acc, key, value) do
    acc ++ [{key, to_string(value)}]
  end

  defp qs_unless_default(acc, _key, value, default) when value == default do
    acc
  end

  defp qs_unless_default(acc, key, value, _default) do
    qs(acc, key, value)
  end

  # ─── ImageKit projection ──────────────────────────────────────────

  defp imagekit_options(pipeline) do
    [
      imagekit_resize(find_op(pipeline, Operations.Resize)),
      imagekit_format(pipeline.output),
      imagekit_blur_sharpen(pipeline),
      imagekit_rotate(find_op(pipeline, Operations.Rotate)),
      imagekit_background(
        find_op(pipeline, Operations.Background),
        find_op(pipeline, Operations.Resize)
      ),
      imagekit_trim(find_op(pipeline, Operations.Trim))
    ]
    |> Enum.concat()
  end

  # ImageKit trims by the colour it detects: `t-true` at threshold 10,
  # `t-<1..99>` at another. It takes no colour.
  defp imagekit_trim(%Operations.Trim{mode: :border, threshold: 10}) do
    ["t-true"]
  end

  defp imagekit_trim(%Operations.Trim{mode: :border, threshold: threshold})
       when is_integer(threshold) do
    ["t-#{min(max(threshold, 1), 99)}"]
  end

  defp imagekit_trim(_trim) do
    []
  end

  defp imagekit_resize(nil) do
    []
  end

  defp imagekit_resize(%Operations.Resize{} = resize) do
    r = %{resize | gravity: imagekit_placement(resize)}
    {crop_key, crop_value} = imagekit_crop(r)

    []
    |> ik_opt("w", imagekit_side(r.width))
    |> ik_opt("h", imagekit_side(r.height))
    |> ik_opt("ar", imagekit_ratio(r.width, r.height))
    |> ik_opt_unless_default("dpr", r.dpr, 1)
    |> ik_opt(crop_key, crop_value)
    |> ik_opt_unless_default("fo", imagekit_focus(r.gravity), "center")
    |> ik_opt("x", crop_coordinate(r.gravity, :crop_offset, 0))
    |> ik_opt("y", crop_coordinate(r.gravity, :crop_offset, 1))
    |> ik_opt("xc", crop_coordinate(r.gravity, :crop_center, 0))
    |> ik_opt("yc", crop_coordinate(r.gravity, :crop_center, 1))
    # ImageKit's `z-<float>` is face-zoom in `[0, 1]`. Only
    # meaningful with `fo-face`; emitted regardless to match the
    # IR.
    |> ik_opt_unless_default("z", imagekit_face_zoom(r.face_zoom), nil)
  end

  # A side of 1 is one pixel, so the whole of the image's is the largest
  # fraction below it, which the live CDN rounds to the whole.
  defp imagekit_side({:relative, fraction, _rounding})
       when is_number(fraction) and fraction > 0 do
    part_of_side(fraction, 0.99999)
  end

  defp imagekit_side(side) do
    whole_side(side)
  end

  defp imagekit_ratio(width, {:ratio, ratio})
       when not is_nil(width) and is_number(ratio) and ratio > 0 do
    {height_part, width_part} = whole_parts(ratio)
    "#{width_part}-#{height_part}"
  end

  defp imagekit_ratio({:ratio, ratio}, height)
       when not is_nil(height) and is_number(ratio) and ratio > 0 do
    {width_part, height_part} = whole_parts(ratio)
    "#{width_part}-#{height_part}"
  end

  defp imagekit_ratio(_width, _height) do
    nil
  end

  # `ar-` takes whole numbers: the smallest that give the ratio, or the
  # nearest to it.
  defp whole_parts(ratio) do
    ratio =
      ratio
      |> max(0.001)
      |> min(1000)

    error = fn part -> abs(max(round(ratio * part), 1) / part - ratio) end
    part = Enum.find(1..1000, &(error.(&1) < 1.0e-9)) || Enum.min_by(1..1000, error)

    {max(round(ratio * part), 1), part}
  end

  # A crop placed in pixels needs a box to crop to. With one dimension
  # nothing is cropped, and ImageKit ignores the resize when given a place
  # for it, so the place is left out. An extract cuts with either.
  defp imagekit_placement(%Operations.Resize{
         fit: fit,
         width: width,
         height: height,
         gravity: {form, _, _}
       })
       when form in [:crop_offset, :crop_center] and fit != :extract and
              (is_nil(width) or is_nil(height)) do
    :center
  end

  defp imagekit_placement(%Operations.Resize{gravity: gravity}) do
    gravity
  end

  # ImageKit's crop strategies are `c-` and its crop modes `cm-`; it
  # ignores one under the other's key. Its default, `maintain_ratio`, is
  # `:cover`. With a single dimension, `:contain` and `:cover` give the
  # same image, so neither is written. `:crop`, a cover that never
  # enlarges, has no ImageKit form and is written as a cover.
  defp imagekit_crop(%Operations.Resize{fit: fit, width: width, height: height})
       when fit in [:contain, :cover, :crop] and (is_nil(width) or is_nil(height)) do
    {"c", nil}
  end

  defp imagekit_crop(%Operations.Resize{fit: fit}) do
    imagekit_fit(fit)
  end

  defp imagekit_face_zoom(z) when is_number(z) and z > 0.0 do
    :erlang.float_to_binary(min(z, 1) * 1.0, [:compact, decimals: 4])
  end

  defp imagekit_face_zoom(_) do
    nil
  end

  defp imagekit_fit(:contain) do
    {"c", "at_max_enlarge"}
  end

  # ImageKit has no enlarge-only fit; a contain is the nearest.
  defp imagekit_fit(:scale_up) do
    {"c", "at_max_enlarge"}
  end

  defp imagekit_fit(:scale_down) do
    {"c", "at_max"}
  end

  defp imagekit_fit(:squeeze) do
    {"c", "force"}
  end

  defp imagekit_fit(:outside) do
    {"c", "at_least"}
  end

  defp imagekit_fit(:extract) do
    {"cm", "extract"}
  end

  # `pad_resize` enlarges, so it is `:pad`, and the nearest to
  # `:pad_scale_down`. `pad_extract` is `:pad_extract`, and the nearest
  # `:pad_unscaled`: it pads a smaller image unscaled, but cuts a larger
  # one rather than grow the canvas.
  defp imagekit_fit(fit) when fit in [:pad, :pad_scale_down, :pad_extend] do
    {"cm", "pad_resize"}
  end

  defp imagekit_fit(fit) when fit in [:pad_unscaled, :pad_extract] do
    {"cm", "pad_extract"}
  end

  defp imagekit_fit(_cover) do
    {"c", nil}
  end

  # ImageKit places a crop by its top-left corner (`x`, `y`) or its
  # centre (`xc`, `yc`), in the pixels of the resized image, or of the
  # original under `cm-extract`.
  defp crop_coordinate({form, x, y}, form, index) when is_pixel(x) and is_pixel(y) do
    elem({x, y}, index)
  end

  defp crop_coordinate(_gravity, _form, _index) do
    nil
  end

  defp imagekit_focus(:center) do
    "center"
  end

  defp imagekit_focus(:auto) do
    "auto"
  end

  defp imagekit_focus(:face) do
    "face"
  end

  defp imagekit_focus(:north) do
    "top"
  end

  defp imagekit_focus(:south) do
    "bottom"
  end

  defp imagekit_focus(:east) do
    "right"
  end

  defp imagekit_focus(:west) do
    "left"
  end

  defp imagekit_focus(:north_east) do
    "top_right"
  end

  defp imagekit_focus(:north_west) do
    "top_left"
  end

  defp imagekit_focus(:south_east) do
    "bottom_right"
  end

  defp imagekit_focus(:south_west) do
    "bottom_left"
  end

  defp imagekit_focus(_) do
    nil
  end

  defp imagekit_format(nil) do
    []
  end

  # ImageKit's JPEG is baseline unless `pr-true` (measured on the live CDN).
  defp imagekit_format(%Operations.Format{} = f) do
    progressive =
      if jpeg_scan(f) == :progressive do
        "true"
      end

    []
    |> ik_opt("f", imagekit_format_atom(f.type))
    |> ik_opt_unless_default("q", f.quality, 80)
    |> ik_opt("pr", progressive)
  end

  defp imagekit_format_atom(:auto) do
    "auto"
  end

  defp imagekit_format_atom(type) when type in [:jpeg, :baseline_jpeg] do
    "jpg"
  end

  defp imagekit_format_atom(:png) do
    "png"
  end

  defp imagekit_format_atom(:webp) do
    "webp"
  end

  defp imagekit_format_atom(:avif) do
    "avif"
  end

  defp imagekit_format_atom(_) do
    nil
  end

  defp imagekit_blur_sharpen(pipeline) do
    []
    |> ik_opt("bl", level(blur_sigma(find_op(pipeline, Operations.Blur)), 1, 100))
    |> ik_opt("e", imagekit_sharpen(find_op(pipeline, Operations.Sharpen)))
  end

  # `e-sharpen-N` is an integer from 1 to 10, the sigma itself. A higher
  # one, or none, is ImageKit's default, which sharpens less than 1 does
  # and so is the nearest to a sigma below it.
  #
  # `e-usm-<radius>-<sigma>-<amount>-<threshold>` is an unsharp mask by a
  # Gaussian, whose radius of 0 is none and whose threshold is doubled.
  defp imagekit_sharpen(sharpen) do
    sigma = sharpen_sigma(sharpen)

    cond do
      sigma <= 0 -> nil
      gaussian_mask?(sharpen) -> imagekit_unsharp_mask(sharpen)
      sigma < 0.75 -> "sharpen"
      true -> "sharpen-#{level(sigma, 1, 10)}"
    end
  end

  defp gaussian_mask?(%Operations.Sharpen{method: method, average: average, light: light}) do
    {method, average, light} == {:unsharp_mask, :gaussian, :encoded}
  end

  defp imagekit_unsharp_mask(sharpen) do
    numbers = [
      min(strength(sharpen.radius), 4000),
      min(strength(sharpen.sigma), 1000),
      min(strength(sharpen.amount), 1000),
      2 * min(positive(sharpen.threshold) || 0, 1)
    ]

    "usm-" <> Enum.map_join(numbers, "-", &format_multiplier/1)
  end

  defp imagekit_rotate(%Operations.Rotate{angle: angle}) do
    ik_opt([], "rt", rotation(angle))
  end

  defp imagekit_rotate(_rotate) do
    []
  end

  # `bg-` is also the padding colour of `cm-pad_resize` and
  # `cm-pad_extract`, white without it.
  defp imagekit_background(background, resize) do
    color =
      background
      |> background_color(resize)
      |> color_form()

    ik_opt([], "bg", imagekit_color(color))
  end

  # ImageKit takes `RRGGBB`, upper case in its docs, or `RRGGBBnn` where
  # `nn` is the opacity as a decimal percentage, `00` to `99`.
  defp imagekit_color(:transparent) do
    "FFFFFF00"
  end

  defp imagekit_color({:hex, rgb, 255}) do
    String.upcase(rgb)
  end

  defp imagekit_color({:hex, rgb, alpha}) do
    percent =
      (alpha * 100 / 255)
      |> round()
      |> min(99)
      |> Integer.to_string()
      |> String.pad_leading(2, "0")

    String.upcase(rgb) <> percent
  end

  defp imagekit_color({:name, name}) do
    name
  end

  defp imagekit_color(nil) do
    nil
  end

  defp ik_opt(acc, _key, nil) do
    acc
  end

  defp ik_opt(acc, key, value) do
    acc ++ ["#{key}-#{value}"]
  end

  defp ik_opt_unless_default(acc, _key, value, default) when value == default do
    acc
  end

  defp ik_opt_unless_default(acc, key, value, _default) do
    ik_opt(acc, key, value)
  end

  # ─── IIIF Image API 3.0 projection ───────────────────────────────
  #
  # IIIF URL grammar is positional, not key=value:
  #
  #   {host}{prefix}/{identifier}/{region}/{size}/{rotation}/{quality}.{format}
  #
  # The five segments are always emitted (the spec requires it).
  # Where the IR has no equivalent for a IIIF concept, we emit the
  # spec's "no-op" sentinel: `full` for region, `max` for size,
  # `0` for rotation, `default` for quality.

  # The identifier is one path segment, so every reserved character in
  # it is escaped (`subdir/cat.jpg` becomes `subdir%2Fcat.jpg`), and an
  # escape the source already has is not escaped again. The grammar has
  # no query: a path's own query follows the whole URL.
  defp iiif_source({path, query}) do
    if absolute?(path) do
      {escape_absolute(path, query), ""}
    else
      identifier =
        path
        |> URI.decode()
        |> URI.encode(&URI.char_unreserved?/1)

      {identifier, query}
    end
  end

  # Region — `Operations.Crop` projects to the IIIF region segment.
  # When absent, defaults to `full`. The :cover-fit collision
  # documented in the moduledoc is NOT auto-mapped to `square`
  # (decision: drop).
  defp iiif_region(nil) do
    "full"
  end

  defp iiif_region(%{__struct__: mod, units: :square}) when mod == Operations.Crop do
    "square"
  end

  defp iiif_region(%{__struct__: mod, x: x, y: y, width: w, height: h, units: :percent})
       when mod == Operations.Crop do
    "pct:#{format_iiif_num(x)},#{format_iiif_num(y)},#{format_iiif_num(w)},#{format_iiif_num(h)}"
  end

  # IIIF takes whole pixels with no sign.
  defp iiif_region(%{__struct__: mod, x: x, y: y, width: w, height: h})
       when mod == Operations.Crop and is_number(x) and is_number(y) and is_number(w) and
              is_number(h) do
    Enum.map_join(
      [iiif_pixels(x, 0), iiif_pixels(y, 0), iiif_pixels(w, 1), iiif_pixels(h, 1)],
      ",",
      &Integer.to_string/1
    )
  end

  # Defensive — absorb a Crop op even if `Operations.Crop` is not yet
  # defined in image_plug. Lets Phase 1 ship before Phase 2 lands
  # the IR addition; it just always produces `full`.
  defp iiif_region(_) do
    "full"
  end

  defp iiif_pixels(value, least) do
    value
    |> min(@longest_side)
    |> round()
    |> max(least)
  end

  # Size — Resize maps onto the size segment with the spec's
  # comma syntax. Upscale prefix `^` (3.0 only) is emitted when
  # `Resize.upscale?` is true.
  # IIIF sizes before it rotates. A quarter turn that comes before the
  # resize, as the components' does, makes the width and height those
  # of the rotated image, so they are swapped in the size segment.
  defp iiif_rotated_resize(pipeline) do
    resize = find_op(pipeline, Operations.Resize)
    rotate = find_op(pipeline, Operations.Rotate)

    if quarter_turn_before_resize?(resize, rotate) do
      %{resize | width: resize.height, height: resize.width}
    else
      resize
    end
  end

  defp quarter_turn_before_resize?(%Operations.Resize{}, %Operations.Rotate{
         angle: angle,
         before_resize: true
       })
       when is_number(angle) do
    rotation(angle) in [90, 270]
  end

  defp quarter_turn_before_resize?(_resize, _rotate) do
    false
  end

  # IIIF has sides in whole pixels, or one percentage for both. It has no
  # device-pixel ratio, so they are written in device pixels. The smaller of
  # two fractions fits the image inside both, as `!w,h` does.
  defp iiif_sides(%Operations.Resize{width: width, height: height} = resize) do
    case {iiif_side(width, resize), iiif_side(height, resize)} do
      {nil, nil} -> %{resize | width: nil, height: nil, size_pct: iiif_percent(resize)}
      {width, height} -> %{resize | width: width, height: height}
    end
  end

  defp iiif_sides(resize) do
    resize
  end

  defp iiif_side(side, resize) when is_number(side) do
    scaled_side(side, resize)
  end

  defp iiif_side(_side, _resize) do
    nil
  end

  defp iiif_percent(%Operations.Resize{width: width, height: height, size_pct: percent} = resize) do
    fractions = for {:relative, fraction, _} <- [width, height], is_number(fraction), do: fraction

    case fractions do
      [] ->
        percent

      [_ | _] ->
        percent_within(Enum.min(fractions) * 100 * density(resize), iiif_upscale?(resize))
    end
  end

  defp percent_within(percent, true) do
    percent
  end

  defp percent_within(percent, false) do
    min(percent, 100)
  end

  defp iiif_size(nil) do
    "max"
  end

  # `:pad_unscaled` and `:pad_extract` never scale, so IIIF serves the
  # image at its own size.
  defp iiif_size(%Operations.Resize{fit: fit}) when fit in [:pad_unscaled, :pad_extract] do
    "max"
  end

  # With no size there is nothing to scale to, and `^max` asks for the
  # largest enlargement the server allows, so it is written only for a
  # resize that asks for that (image_plug's `largest?`, from `^max`).
  defp iiif_size(%Operations.Resize{width: nil, height: nil, size_pct: nil} = resize) do
    if Map.get(resize, :largest?) == true and resize.upscale? == true do
      "^max"
    else
      "max"
    end
  end

  defp iiif_size(%Operations.Resize{} = r) do
    upscale_prefix =
      if iiif_upscale?(r) do
        "^"
      else
        ""
      end

    body = iiif_size_body(r)
    "#{upscale_prefix}#{body}"
  end

  # `:scale_down`, `:crop`, `:pad`, `:extract` and `:aspect_crop` never
  # enlarge, so they never take IIIF's `^` upscale prefix.
  defp iiif_upscale?(%Operations.Resize{fit: fit})
       when fit in [:scale_down, :crop, :pad, :pad_scale_down, :extract, :aspect_crop] do
    false
  end

  defp iiif_upscale?(%Operations.Resize{upscale?: upscale?}) do
    upscale?
  end

  defp iiif_size_body(%Operations.Resize{width: nil, height: nil} = r) do
    case Map.get(r, :size_pct) do
      nil -> "max"
      0 -> "max"
      pct when is_number(pct) and pct > 0 -> "pct:#{format_iiif_num(pct)}"
      _ -> "max"
    end
  end

  # A `w,` or `,h` larger than the image is an error in IIIF. A box with one
  # very long side (`!w,99999`) should avoid that, but servers in use answer
  # it with the full-size image or an error, so the plain form is written.
  defp iiif_size_body(%Operations.Resize{width: w, height: nil}) do
    "#{w},"
  end

  defp iiif_size_body(%Operations.Resize{width: nil, height: h}) do
    ",#{h}"
  end

  defp iiif_size_body(%Operations.Resize{width: w, height: h, fit: :squeeze}) do
    "#{w},#{h}"
  end

  # IIIF's size can only fit the whole image within a box (`!w,h`) or
  # stretch it to one (`w,h`). It cannot crop or pad, so every fit
  # other than `:squeeze` fits within the box rather than distort.
  defp iiif_size_body(%Operations.Resize{width: w, height: h}) do
    "!#{w},#{h}"
  end

  # Rotation — IIIF 3.0 accepts any 0..360 angle plus an optional
  # leading `!` for mirror-then-rotate. We don't currently emit
  # the mirror form (no IR for it).
  # IIIF takes `0..360`, so the angle is normalised first.
  defp iiif_rotation(%Operations.Rotate{angle: angle}) do
    angle
    |> rotation()
    |> iiif_degrees()
  end

  defp iiif_rotation(_rotate) do
    "0"
  end

  defp iiif_degrees(nil) do
    "0"
  end

  defp iiif_degrees(degrees) do
    format_iiif_num(degrees)
  end

  # Quality — IIIF defines `default | color | gray | bitonal`.
  # We map saturation=0 to `gray` and a Threshold, black and white, to
  # `bitonal`; everything else is `default`.
  defp iiif_quality(pipeline) do
    cond do
      iiif_grayscale?(pipeline) -> "gray"
      iiif_bitonal?(pipeline) -> "bitonal"
      true -> "default"
    end
  end

  defp iiif_grayscale?(pipeline) do
    case find_op(pipeline, Operations.Adjust) do
      %Operations.Adjust{saturation: s} when s == +0.0 -> true
      _ -> false
    end
  end

  defp iiif_bitonal?(pipeline) do
    match?(%Operations.Threshold{}, find_op(pipeline, Operations.Threshold))
  end

  # Format — IIIF requires a literal extension. `:auto` falls
  # back to the configured `:iiif_format` default (jpg).
  defp iiif_format_extension(nil, default) do
    iiif_format_atom(default)
  end

  defp iiif_format_extension(%Operations.Format{type: :auto}, default) do
    iiif_format_atom(default)
  end

  defp iiif_format_extension(%Operations.Format{type: type}, _default) do
    iiif_format_atom(type)
  end

  defp iiif_format_atom(:jpeg) do
    "jpg"
  end

  defp iiif_format_atom(:png) do
    "png"
  end

  defp iiif_format_atom(:gif) do
    "gif"
  end

  defp iiif_format_atom(:webp) do
    "webp"
  end

  defp iiif_format_atom(:tiff) do
    "tif"
  end

  defp iiif_format_atom(:jp2) do
    "jp2"
  end

  defp iiif_format_atom(:pdf) do
    "pdf"
  end

  defp iiif_format_atom(_) do
    "jpg"
  end

  # IIIF numbers — integers as integers, floats compactly. The
  # spec doesn't mandate trailing-zero stripping but cleaner URLs.
  defp format_iiif_num(n) when is_integer(n) do
    Integer.to_string(n)
  end

  defp format_iiif_num(n) when is_float(n) do
    if n == trunc(n) do
      Integer.to_string(trunc(n))
    else
      :erlang.float_to_binary(n, [:compact, decimals: 4])
    end
  end
end
