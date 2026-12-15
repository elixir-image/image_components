defmodule Image.Components do
  @moduledoc """
  Phoenix.Component wrappers for the `image` / `image_plug`
  ecosystem.

  Exposes two LiveView-friendly components — `<.image>` and
  `<.picture>` — that take per-transform attributes (width,
  height, fit, format, blur, brightness, …), build a canonical
  `Image.Plug.Pipeline`, and project that pipeline onto the URL
  grammar of one of five supported providers via
  `Image.Components.URL`: four commercial image CDNs (Cloudflare
  Images, Cloudinary, imgix, ImageKit) plus
  [IIIF Image API 3.0](https://iiif.io/api/image/3.0/).

  Use this module like any other Phoenix.Component:

      defmodule MyAppWeb.PageLive do
        use MyAppWeb, :live_view
        import Image.Components

        def render(assigns) do
          ~H\"\"\"
          <.image src="/uploads/cat.jpg" provider={:cloudflare} width={600} fit={:cover} />
          \"\"\"
        end
      end

  Each component renders a plain HTML element (`<img>` or
  `<picture>`); the only "magic" is constructing the URL. There
  is no JavaScript and no LiveView-specific behavior.

  Beyond the transform attributes, both components take `widths`
  and `sizes` for a generated `srcset`, `aspect_ratio` for the
  `<img>`'s intrinsic size, `sign` for signed URLs, `source_prefix`
  to strip a leading path from `src`, and `placeholder` with a
  Content-Security-Policy `nonce` for a blurred placeholder. An
  attribute value outside its domain is left out of the URL; the
  components never raise on one.

  ## Provider feature gaps

  Not every transform is expressible in every CDN's URL grammar.
  Operations that don't have a faithful equivalent are silently
  dropped from the URL projection — see the "Coverage" and
  "Provider semantic differences" sections of
  `Image.Components.URL` for what each provider carries.

  """

  use Phoenix.Component

  alias Image.Components.Style
  alias Image.Components.URL
  alias Image.Plug.Pipeline
  alias Image.Plug.Pipeline.Operations

  @providers ~w(cloudflare cloudinary imgix imagekit iiif)a

  # A placeholder is interpolated into CSS, so only a base64 image
  # data URI (no quotes, spaces or parentheses) is accepted, and it
  # is capped so that a full-size image is not inlined by mistake.
  @placeholder_pattern ~r/\Adata:image\/(?:webp|png|jpeg|gif|avif);base64,[A-Za-z0-9+\/]+={0,2}\z/
  @max_placeholder_bytes 16_384

  # The values the `Image.Plug.Pipeline` IR accepts. An attribute
  # outside its domain is dropped from the pipeline rather than
  # carried into a URL or raised on.
  @fits [
    :contain,
    :cover,
    :crop,
    :pad,
    :scale_down,
    :squeeze,
    :outside,
    :extract,
    :aspect_crop,
    :scale_up,
    :pad_scale_down,
    :pad_unscaled,
    :pad_extract,
    :pad_extend
  ]
  @gravities [
    :auto,
    :face,
    :center,
    :north,
    :south,
    :east,
    :west,
    :north_east,
    :north_west,
    :south_east,
    :south_west
  ]

  # The fits that cut or pad without scaling, and the providers that have
  # them and can scale the result in a later stage. The other providers
  # write each as a fit that scales.
  @unscaled_fits [:extract, :pad_unscaled, :pad_extract]
  @unscaled_providers [:cloudinary, :imagekit]

  # Far above the sigma at which any provider stops, so that scaling one
  # cannot overflow a float.
  @max_sigma 1.0e6

  # More pixels than any provider has in a side of an image. A larger number
  # is no size, and dividing by it can overflow a float.
  @max_dimension 10_000_000

  # The providers whose `:scale_up` never shrinks an image to its box.
  @unshrinking_providers [:cloudflare, :cloudinary]
  @formats [
    :auto,
    :avif,
    :jxl,
    :webp,
    :jpeg,
    :baseline_jpeg,
    :png,
    :gif,
    :tiff,
    :jp2,
    :pdf,
    :json
  ]

  # The image formats each provider's URL can ask for. A `<source>` in any
  # other would promise a type its URL does not answer with. AVIF is not an
  # IIIF format, and only Cloudinary (`f_jxl`) and imgix (`fm=jxl`) write a
  # JPEG XL: ImageKit's `f-jxl` is a JPEG and Cloudflare's `format=jxl` a 400.
  @source_formats %{
    cloudflare: [:auto, :avif, :webp, :jpeg, :baseline_jpeg],
    cloudinary: [:auto, :avif, :jxl, :webp, :jpeg, :baseline_jpeg, :png],
    imgix: [:auto, :avif, :jxl, :webp, :jpeg, :baseline_jpeg, :png],
    imagekit: [:auto, :avif, :webp, :jpeg, :baseline_jpeg, :png],
    iiif: [:auto, :webp, :jpeg, :baseline_jpeg, :png, :gif, :tiff, :jp2]
  }

  @iiif_qualities [:default, :color, :gray, :bitonal]

  @doc """
  Renders an `<img>` whose `src` is built by projecting the
  attribute set onto the configured CDN provider's URL grammar.

  ### Attributes

  * `src` — the canonical, *untransformed* source path or URL
    (e.g. `/uploads/cat.jpg`). Characters a URL cannot hold are
    percent-encoded, escapes it already has are kept, and its query
    (`~p"/images/cat.jpg"` gains `?vsn=d` in production) stays the
    URL's query. Required.

  * `provider` — `:cloudflare`, `:cloudinary`, `:imgix`,
    `:imagekit` or `:iiif`. Any other value has no URL to build, so
    the `<img>` shows `src` as given. Required.

  * `host` — optional URL prefix (e.g. `"https://cdn.example.com"`
    or `"/img"`). Defaults to `""` (relative URL).

  * `source_prefix` — a leading path removed from `src` before it
    is placed in the URL. With `src="/uploads/site/cat.jpg"` and
    `source_prefix="/uploads"` the URL carries `/site/cat.jpg`, so
    an `image_plug` file resolver can be rooted at the uploads
    directory instead of the whole static folder. Whole path
    segments only; a `src` that does not start with it is used as
    given. Optional.

  * `width`, `height` — pixel dimensions. They set the transform
    and are emitted as the `<img>`'s `width` and `height`
    attributes, so the browser reserves the space before the image
    loads. Optional.

  * `aspect_ratio` — the output's width-to-height ratio, as a
    number (`1.5`) or a `{width, height}` tuple of positive
    integers (such as the source's stored dimensions). When only
    one of `width` and `height` is given, the other `<img>`
    attribute is derived from it; the transform is unchanged.
    Invalid values are ignored. Optional.

  * `widths` — a list of pixel widths. Each becomes one
    `<url> <w>w` row of a generated `srcset`, keeping the
    `width`:`height` ratio when both are given and leaving out
    `dpr`. Every row shows what `src` shows: with a fit that cuts
    or pads without scaling (`:extract`, `:pad_unscaled`,
    `:pad_extract`), Cloudinary and ImageKit scale the `src` image
    to each width. `blur` and `sharpen` scale with the row, from
    `width`. Invalid entries are dropped. Optional.

  * `sizes` — the `sizes` attribute. When `widths` generates the
    `srcset` and no `sizes` is given it defaults to
    `"(min-width: <width>px) <width>px, 100vw"`, or `"100vw"`
    without a `width`. Optional.

  * `srcset` — an explicit `srcset`, emitted as given in place of
    the generated one. Optional.

  * `placeholder` — a low-quality placeholder shown as the `<img>`'s
    background while the image loads: a base64 `data:image/…` URI
    of at most 16 KiB, as `Image.Components.Placeholder` builds.
    Anything else is ignored. The background stays behind
    transparent areas of the loaded image. Optional.

  * `nonce` — the page's Content-Security-Policy nonce. With a
    `placeholder`, the component emits a `<style nonce="…">`
    element that sets the background through a generated class, so
    a policy that refuses inline `style` attributes
    (`style-src-attr 'none'`) still shows it. Without a `nonce` the
    background goes in the `<img>`'s `style` attribute. Optional.

  * `sign` — a non-empty list of secret keys. Every URL emitted
    (`src` and each generated `srcset` row) is signed with the
    first key in the provider's own scheme: the API secret on
    Cloudinary, the secure URL token on imgix and the private key
    on ImageKit. On Cloudflare and IIIF, which have none, it is the
    `?sig=` HMAC that `Image.Plug.Signing` verifies. Any other
    value leaves the URLs unsigned, which a back-end that requires
    signatures refuses. Keep the keys in runtime configuration, not
    in templates. Optional.

  * `sign_expires_at` — a `DateTime` or unix-seconds integer at
    which the signatures expire. Ignored by Cloudinary, whose
    signatures do not. Optional.

  * `fit` — one of `:contain`, `:cover`, `:crop`, `:pad`,
    `:scale_down`, `:squeeze`, `:aspect_crop` (crop to the box's
    aspect ratio without enlarging), `:outside` (scale to cover the
    box without cropping), `:extract` (cut the box from the
    original without resizing), `:scale_up` (enlarge to fit only an
    image smaller than the box), `:pad_scale_down` (fit without
    enlarging, then pad), `:pad_unscaled` (pad without scaling, growing
    the canvas for a larger image), `:pad_extract` (pad without
    scaling, cutting a larger image to the box) or `:pad_extend` (fit
    and fill the rest of the box by repeating the edge pixels, imgix
    `fit=clamp`). Each provider writes the nearest fit
    it has; see the URL module's documentation. Defaults to
    `:contain`, the whole image within `width` and `height`, which
    enlarges a smaller image. Optional.

  * `gravity` — `:center`, `:auto`, `:face`, `:north`, `:south`,
    `:east`, `:west`, `:north_east`, `:north_west`,
    `:south_east`, `:south_west`, `{:xy, x, y}` (the crop's position
    as a fraction of the slack, each in `0..1`, which only Cloudflare
    carries), `{:focal, x, y}` (a focal point relative to the image,
    each in `0..1`, which the crop centres on and only imgix carries),
    `{:pixel, x, y}` (a focal point in source pixels, which only
    Cloudinary carries), or `{:crop_offset, x, y}` and
    `{:crop_center, x, y}` (the crop's top-left corner or centre in
    the pixels of the resized image, or of the original with
    `fit={:extract}` or `fit={:pad_extract}`, which only ImageKit
    carries, and Cloudinary too with `fit={:pad_extract}`). Optional.

  * `dpr` — device-pixel-ratio multiplier, a positive integer. IIIF has none, so its size is `width` and `height` times `dpr`. Optional.

  * `face_zoom` — float in `[0.0, 1.0]` controlling how tightly a face-aware crop hugs the detected face. `0.0` is a loose crop with lots of context, `1.0` hugs the bounding box. Only meaningful with `gravity={:face}`. Optional.

  * `format` — `:auto`, `:jpeg`, `:png`, `:webp`, `:avif`, `:jxl`. `:auto`
    lets the CDN choose from the browser's `Accept` header, as does a
    `quality` with no `format`. Without either, no format is asked for.
    `:baseline_jpeg` is a JPEG that is never progressive; imgix has
    none, so it writes `jpg`, which is progressive above 128x128.
    Cloudflare has no `:png`: it answers a PNG for an image with alpha
    and a JPEG otherwise, so none is asked for. Cloudflare also takes
    `:json`, and IIIF `:gif`, `:tiff`, `:jp2` and `:pdf`. Only Cloudinary
    and imgix write `:jxl`, JPEG XL. A format the provider
    has no URL for is left out, or is a JPEG on IIIF, whose URL always
    names one. Optional.

  * `quality` — `1..100`. Optional.

  * `blur`, `sharpen` — sigma (float ≥ 0), written on each CDN's own
    scale so that it is about as strong on each; `1.0` is the usual sharpen
    for an image scaled down. Optional.

  * `brightness`, `contrast`, `saturation`, `gamma` — multipliers where `1.0` means no change. Each is written within the CDN's own range, so a `contrast` or `saturation` above `2.0` is `2.0` on Cloudinary and imgix. Optional.

  * `vignette` — fades the image to transparency towards its edges, along an
    ellipse, or to white in a JPEG. A strength above `0` and up to `1.0`, a
    higher one being a softer fade; `0` is no vignette. Only Cloudinary has
    one, and the other providers drop it. Optional.

  * `tint` — colour as a hex string (`"#aabbcc"` or `"aabbcc"`) or an `[r, g, b]` integer list. Only imgix's `monochrome=` carries this; other providers drop it. Optional.

  * `rotate` — clockwise rotation in degrees, any number, normalised to `0...360`. The rotation comes before the resize, so `width` and `height` are those of the rotated image. imgix, ImageKit and IIIF take any angle; Cloudinary takes whole degrees, so `22.5` is written as `23`; Cloudflare takes only `90`, `180` and `270` and drops any other. imgix keeps the frame and zooms the rotated image to fill it, even for a quarter turn. Optional.

  * `trim` — `true` trims a uniform border, by the colour the CDN detects: Cloudflare `trim=border`, Cloudinary `e_trim:4`, imgix `trim=auto` and ImageKit `t-true`, each at the same tolerance. IIIF drops it. Optional.

  * `background` — a hex colour, `"#rgb"`, `"#rrggbb"` or `"#rrggbbaa"`, that fills transparency and the padding of the pad fits, which is white without it. Each provider gets it in its own form; IIIF drops it. Optional.

  * `cloudinary_account` — the Cloudinary `<cloud-name>` segment. Defaults to `"demo"`.

  * `imagekit_endpoint` — the ImageKit per-account endpoint segment. Defaults to `"demo"`.

  * `class`, `alt`, plus any other arbitrary HTML attributes — passed through to the rendered `<img>` via `:rest`.

  A transform attribute whose value is outside the domain described
  above (a `width` of `0`, a `quality` of `101`, a `fit` that is not
  one of the listed atoms, a string where a number is expected) is
  left out of the URL. One that is always part of the URL (`host`,
  `cloudinary_account`, `imagekit_endpoint`, `iiif_prefix`) is its
  default instead. The component never raises on one.

  ### Returns

  * Renders a single `<img>` element.

  ### Examples

      <.image src="/cat.jpg" provider={:cloudflare} width={600} fit={:cover} />

      <.image
        src="/cat.jpg"
        provider={:cloudflare}
        width={800}
        aspect_ratio={{3000, 2000}}
        widths={[400, 800, 1600]}
        sizes="(max-width: 768px) 100vw, 800px"
      />

      <.image
        src="/cat.jpg"
        provider={:imgix}
        host="https://my-source.imgix.net"
        width={800}
        format={:webp}
        quality={80}
        blur={5.0}
      />

  """
  attr(:src, :string, required: true)
  attr(:provider, :atom, values: @providers, required: true)
  attr(:host, :string, default: "")
  attr(:width, :integer, default: nil)
  attr(:height, :integer, default: nil)
  attr(:fit, :atom, default: nil)
  attr(:gravity, :any, default: nil)
  attr(:dpr, :integer, default: nil)
  attr(:face_zoom, :float, default: nil)
  attr(:format, :atom, default: nil)
  attr(:quality, :integer, default: nil)
  attr(:blur, :float, default: nil)
  attr(:sharpen, :float, default: nil)
  attr(:brightness, :float, default: nil)
  attr(:contrast, :float, default: nil)
  attr(:saturation, :float, default: nil)
  attr(:gamma, :float, default: nil)
  attr(:vignette, :float, default: nil)
  attr(:tint, :any, default: nil)
  attr(:rotate, :any, default: nil)
  attr(:trim, :any, default: nil)
  attr(:background, :any, default: nil)
  # IIIF-specific. `:region` defines a sub-rectangle of the source
  # image (`:full`, `:square`, `{:pixels, x, y, w, h}`, or
  # `{:percent, x, y, w, h}`).
  # `:iiif_quality` is one of `:default`, `:color`, `:gray`,
  # `:bitonal` per the IIIF spec — distinct from `:quality` (which
  # is the compression quality `1..100`). Both are honoured by the
  # `:iiif` provider; other providers ignore them.
  attr(:region, :any, default: nil)
  attr(:iiif_quality, :atom, values: [:default, :color, :gray, :bitonal, nil], default: nil)
  attr(:cloudinary_account, :string, default: "demo")
  attr(:imagekit_endpoint, :string, default: "demo")
  # IIIF server prefix segment; e.g. `"/iiif/3"` for an Image API
  # 3.0 server. Only used when `provider: :iiif`.
  attr(:iiif_prefix, :string, default: "/iiif/3")
  # Fallback format extension when `Format.type` is `:auto`. IIIF
  # requires an explicit format in the URL.
  attr(:iiif_format, :atom, default: :jpeg)
  attr(:source_prefix, :string, default: nil)
  attr(:placeholder, :string, default: nil)
  attr(:nonce, :string, default: nil)
  attr(:sign, :list, default: nil)
  attr(:sign_expires_at, :any, default: nil)
  attr(:aspect_ratio, :any, default: nil)
  attr(:widths, :list, default: [])
  attr(:srcset, :string, default: nil)
  attr(:sizes, :string, default: nil)
  attr(:rest, :global, include: ~w(alt class loading decoding fetchpriority))

  def image(assigns) do
    url_options = url_options(assigns)
    url = build_url(assigns.provider, build_pipeline(assigns), url_options)
    {width, height} = intrinsic_size(assigns)
    {srcset, sizes} = srcset_and_sizes(assigns, url_options, width)

    assigns =
      assigns
      |> assign(
        __src: url,
        __width: width,
        __height: height,
        __srcset: srcset,
        __sizes: sizes
      )
      |> assign(placeholder_assigns(assigns))

    ~H"""
    <style :if={@__placeholder_css} nonce={@__nonce}><%= @__placeholder_css %></style>
    <img
      src={@__src}
      width={@__width}
      height={@__height}
      srcset={@__srcset}
      sizes={@__sizes}
      {@__rest}
    />
    """
  end

  @doc """
  Renders a `<picture>` element with format-specific
  `<source srcset>` rows that share the rest of the transform
  set, plus a fallback `<img>`.

  ### Attributes

  Same as `image/1`, with one extra:

  * `formats` — list of formats to emit as `<source>` rows.
    Defaults to `[:avif, :webp]`, or to none with
    `provider={:iiif}`, whose servers need not have either. A
    format the provider has no URL for gets no row: `:avif` on
    IIIF, for example. `:jxl` (JPEG XL, which Safari shows and most
    other browsers do not) is never a default; ask for it, first, with
    `formats={[:jxl, :avif, :webp]}` on Cloudinary or imgix. The
    fallback `<img>` uses `format` if given,
    otherwise the original format.

  `width`, `height` and `aspect_ratio` set the fallback `<img>`'s
  `width` and `height` attributes. With `widths`, each `<source>`
  and the fallback `<img>` carry a width-descriptor `srcset` in
  their own format, and all of them carry `sizes`. An explicit
  `srcset` replaces the fallback `<img>`'s only; the `<source>`
  rows keep theirs.

  `placeholder` and `nonce` apply to the fallback `<img>`; the
  `<style>` element, when there is one, comes before `<picture>`.

  ### Returns

  * Renders a `<picture>` element with one `<source>` per
    format the provider can write and a single `<img>` fallback.

  ### Examples

      <.picture src="/cat.jpg" provider={:cloudflare} width={600} formats={[:avif, :webp]} />

      <.picture src="/cat.jpg" provider={:cloudflare} width={600} aspect_ratio={1.5} widths={[300, 600, 1200]} />

  """
  attr(:src, :string, required: true)
  attr(:provider, :atom, values: @providers, required: true)
  attr(:host, :string, default: "")
  attr(:formats, :list, default: nil)
  attr(:width, :integer, default: nil)
  attr(:height, :integer, default: nil)
  attr(:fit, :atom, default: nil)
  attr(:gravity, :any, default: nil)
  attr(:dpr, :integer, default: nil)
  attr(:face_zoom, :float, default: nil)
  attr(:format, :atom, default: nil)
  attr(:quality, :integer, default: nil)
  attr(:blur, :float, default: nil)
  attr(:sharpen, :float, default: nil)
  attr(:brightness, :float, default: nil)
  attr(:contrast, :float, default: nil)
  attr(:saturation, :float, default: nil)
  attr(:gamma, :float, default: nil)
  attr(:vignette, :float, default: nil)
  attr(:tint, :any, default: nil)
  attr(:rotate, :any, default: nil)
  attr(:trim, :any, default: nil)
  attr(:background, :any, default: nil)
  attr(:region, :any, default: nil)
  attr(:iiif_quality, :atom, values: [:default, :color, :gray, :bitonal, nil], default: nil)
  attr(:cloudinary_account, :string, default: "demo")
  attr(:imagekit_endpoint, :string, default: "demo")
  attr(:iiif_prefix, :string, default: "/iiif/3")
  attr(:iiif_format, :atom, default: :jpeg)
  attr(:source_prefix, :string, default: nil)
  attr(:placeholder, :string, default: nil)
  attr(:nonce, :string, default: nil)
  attr(:sign, :list, default: nil)
  attr(:sign_expires_at, :any, default: nil)
  attr(:aspect_ratio, :any, default: nil)
  attr(:widths, :list, default: [])
  attr(:sizes, :string, default: nil)
  attr(:srcset, :string, default: nil)
  attr(:rest, :global, include: ~w(alt class loading decoding fetchpriority))

  def picture(assigns) do
    base = Map.drop(assigns, [:formats, :rest])
    url_options = url_options(assigns)
    {width, height} = intrinsic_size(assigns)
    {srcset, sizes} = srcset_and_sizes(base, url_options, width)
    source_sizes = source_sizes(base, width)

    sources =
      assigns.formats
      |> source_formats(assigns.provider)
      |> Enum.map(fn format ->
        row = %{base | format: format}
        %{mime: mime(format), srcset: source_srcset(row, url_options)}
      end)

    fallback_url = build_url(assigns.provider, build_pipeline(base), url_options)

    assigns =
      assigns
      |> assign(
        sources: sources,
        fallback_url: fallback_url,
        __width: width,
        __height: height,
        __srcset: srcset,
        __sizes: sizes,
        __source_sizes: source_sizes
      )
      |> assign(placeholder_assigns(assigns))

    ~H"""
    <style :if={@__placeholder_css} nonce={@__nonce}><%= @__placeholder_css %></style>
    <picture>
      <source :for={s <- @sources} type={s.mime} srcset={s.srcset} sizes={@__source_sizes} />
      <img
        src={@fallback_url}
        width={@__width}
        height={@__height}
        srcset={@__srcset}
        sizes={@__sizes}
        {@__rest}
      />
    </picture>
    """
  end

  # The `<source>` rows' `sizes`: the caller's, or the default
  # when `:widths` generates their rows. Independent of an
  # explicit `srcset`, which only replaces the fallback `<img>`'s.
  defp source_sizes(assigns, width) do
    valid_text(assigns[:sizes]) || generated_sizes(assigns, width)
  end

  defp generated_sizes(assigns, width) do
    case valid_widths(assigns) do
      [] -> nil
      [_ | _] -> default_sizes(width)
    end
  end

  # The `<img>`'s `:rest` attributes, `class` and `style` included, and
  # the placeholder `<style>` element. With a valid placeholder and a
  # nonce, a `<style nonce>` element sets the placeholder as the
  # background of a class derived from it, so a Content-Security-
  # Policy that refuses inline `style` attributes still shows it.
  # Without a nonce the background goes in the `style` attribute.
  # The caller's own `class` and `style` are kept.
  defp placeholder_assigns(assigns) do
    rules =
      assigns[:placeholder]
      |> valid_placeholder()
      |> placeholder_rules()

    style = Style.attributes(assigns.rest, rules, assigns[:nonce], "image-placeholder-")
    %{__placeholder_css: style.css, __nonce: style.nonce, __rest: style.rest}
  end

  defp valid_placeholder(placeholder)
       when is_binary(placeholder) and byte_size(placeholder) <= @max_placeholder_bytes do
    if Regex.match?(@placeholder_pattern, placeholder) do
      placeholder
    else
      nil
    end
  end

  defp valid_placeholder(_placeholder) do
    nil
  end

  defp placeholder_rules(nil) do
    nil
  end

  defp placeholder_rules(placeholder) do
    "background-image:url(#{placeholder});background-size:cover;" <>
      "background-position:center;background-repeat:no-repeat"
  end

  # The formats that get a `<source>`. WebP is optional in IIIF and a server
  # without it answers with an error, which a browser that has chosen the
  # `<source>` does not recover from, so IIIF has none unless asked.
  defp source_formats(formats, provider) do
    written = Map.get(@source_formats, provider, [])

    formats
    |> valid_list(default_formats(provider))
    |> Enum.filter(&(&1 in written))
  end

  defp default_formats(:iiif) do
    []
  end

  defp default_formats(_provider) do
    [:avif, :webp]
  end

  # `value` when it is a proper list, which `Enum` can walk.
  defp valid_list(value, default) do
    if is_list(value) and not List.improper?(value) do
      value
    else
      default
    end
  end

  # An attribute written to the page as it is given, or `nil` when it is not
  # text.
  defp valid_text(value) do
    if is_binary(value) and String.valid?(value) do
      value
    end
  end

  # A `<source>`'s `srcset`: width-descriptor rows when `:widths`
  # is given, otherwise the single URL.
  defp source_srcset(row, url_options) do
    width_srcset(row, url_options) || build_url(row.provider, build_pipeline(row), url_options)
  end

  # ─── shared internals ─────────────────────────────────────────────

  @doc false
  # Build the canonical IR from the component's flat attribute
  # set. Public-but-undocumented for the playground; not part of
  # the stable API.
  def build_pipeline(assigns) do
    resize_fields =
      valid_fields(assigns, [:width, :height, :fit, :gravity, :dpr, :face_zoom])

    adjust_fields = valid_fields(assigns, [:brightness, :contrast, :saturation, :gamma])

    format_fields =
      [type: valid(:format, assigns[:format]), quality: valid(:quality, assigns[:quality])]
      |> Enum.reject(fn {_k, v} -> is_nil(v) end)

    ops =
      []
      |> maybe_prepend(resize_fields, fn fs -> struct(Operations.Resize, fs) end)
      |> maybe_prepend(adjust_fields, fn fs -> struct(Operations.Adjust, fs) end)
      |> maybe_prepend_blur(valid(:blur, assigns[:blur]))
      |> maybe_prepend_sharpen(valid(:sharpen, assigns[:sharpen]))
      |> maybe_prepend_vignette(valid(:vignette, assigns[:vignette]))
      |> maybe_prepend_tint(assigns[:tint])
      |> maybe_prepend_rotate(valid(:rotate, assigns[:rotate]))
      |> maybe_prepend_trim(valid(:trim, assigns[:trim]))
      |> maybe_prepend_background(valid(:background, assigns[:background]))
      |> maybe_apply_iiif_quality(valid(:iiif_quality, assigns[:iiif_quality]))
      |> maybe_prepend_region(valid_region(assigns[:region]))

    output =
      case format_fields do
        [] -> nil
        fs -> struct(Operations.Format, fs)
      end

    %Pipeline{operations: ops, output: output}
  end

  defp valid_fields(assigns, keys) do
    keys
    |> Enum.map(fn key -> {key, valid(key, assigns[key])} end)
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
  end

  # `value` when it is in the IR's domain for `key`, otherwise `nil`.
  # Valid values pass through unchanged.
  defp valid(key, value) when key in [:width, :height, :dpr] do
    positive_integer(value)
  end

  defp valid(:quality, value) when is_integer(value) and value in 1..100 do
    value
  end

  defp valid(:face_zoom, value) when is_number(value) and value >= 0 and value <= 1 do
    value
  end

  defp valid(:fit, value) when value in @fits do
    value
  end

  defp valid(:gravity, value) when value in @gravities do
    value
  end

  defp valid(:gravity, {form, x, y} = value)
       when form in [:xy, :focal] and is_number(x) and is_number(y) and x >= 0 and x <= 1 and
              y >= 0 and y <= 1 do
    value
  end

  defp valid(:gravity, {form, x, y} = value)
       when form in [:pixel, :crop_offset, :crop_center] and is_integer(x) and is_integer(y) and
              x >= 0 and y >= 0 do
    value
  end

  defp valid(:format, value) when value in @formats do
    value
  end

  defp valid(key, value) when key in [:blur, :sharpen] and is_number(value) and value > 0 do
    value
  end

  defp valid(:vignette, value) when is_number(value) and value > 0 and value <= 1 do
    value
  end

  defp valid(key, value)
       when key in [:brightness, :contrast, :saturation] and is_number(value) and value >= 0 do
    value
  end

  defp valid(:gamma, value) when is_number(value) and value > 0 do
    value
  end

  defp valid(:iiif_quality, value) when value in @iiif_qualities do
    value
  end

  defp valid(:rotate, value) when is_number(value) do
    value
  end

  defp valid(:trim, true) do
    true
  end

  defp valid(:background, "#" <> digits) when byte_size(digits) in [3, 6, 8] do
    if String.match?(digits, ~r/\A[0-9a-fA-F]+\z/) do
      "#" <> String.downcase(digits)
    end
  end

  defp valid(_key, _value) do
    nil
  end

  # A region whose origin is non-negative and whose size is positive;
  # percentages stay within `0..100`. Anything else is `nil`.
  defp valid_region({:pixels, x, y, w, h} = region)
       when is_integer(x) and is_integer(y) and is_integer(w) and is_integer(h) and x >= 0 and
              y >= 0 and w > 0 and h > 0 do
    region
  end

  defp valid_region({:percent, x, y, w, h} = region)
       when is_number(x) and is_number(y) and is_number(w) and is_number(h) do
    if percent_span?(x, w) and percent_span?(y, h) do
      region
    else
      nil
    end
  end

  defp valid_region(:full) do
    :full
  end

  defp valid_region(:square) do
    :square
  end

  defp valid_region(_region) do
    nil
  end

  defp percent_span?(origin, size) do
    origin >= 0 and size > 0 and origin + size <= 100
  end

  defp maybe_prepend(ops, [], _builder) do
    ops
  end

  defp maybe_prepend(ops, fields, builder) do
    [builder.(fields) | ops]
  end

  defp maybe_prepend_blur(ops, nil) do
    ops
  end

  defp maybe_prepend_blur(ops, sigma) do
    [%Operations.Blur{sigma: min(sigma, @max_sigma) * 1.0} | ops]
  end

  defp maybe_prepend_sharpen(ops, nil) do
    ops
  end

  defp maybe_prepend_sharpen(ops, sigma) do
    [%Operations.Sharpen{sigma: min(sigma, @max_sigma) * 1.0} | ops]
  end

  defp maybe_prepend_vignette(ops, nil) do
    ops
  end

  defp maybe_prepend_vignette(ops, strength) do
    [%Operations.Vignette{strength: strength * 1.0} | ops]
  end

  defp maybe_prepend_rotate(ops, nil) do
    ops
  end

  # The rotation comes before the resize, so `width` and `height` are
  # those of the rotated image, as Cloudflare documents.
  defp maybe_prepend_rotate(ops, angle) do
    [%Operations.Rotate{angle: angle, before_resize: true} | ops]
  end

  defp maybe_prepend_trim(ops, nil) do
    ops
  end

  defp maybe_prepend_trim(ops, true) do
    [%Operations.Trim{mode: :border} | ops]
  end

  defp maybe_prepend_background(ops, nil) do
    ops
  end

  defp maybe_prepend_background(ops, color) do
    [%Operations.Background{color: color} | ops]
  end

  defp maybe_prepend_tint(ops, nil) do
    ops
  end

  defp maybe_prepend_tint(ops, color) do
    case normalise_color(color) do
      nil -> ops
      [_, _, _] = rgb -> [%Operations.Tint{color: rgb} | ops]
    end
  end

  # `Operations.Tint`'s type is `[non_neg_integer()]`. Accept the
  # convenience forms — hex string ("#aabbcc" or "aabbcc"),
  # already-an-RGB-list — and normalise to a 3-element int
  # list. Anything else is silently dropped.
  defp normalise_color([r, g, b]) when r in 0..255 and g in 0..255 and b in 0..255 do
    [r, g, b]
  end

  defp normalise_color("#" <> rest) do
    normalise_color(rest)
  end

  defp normalise_color(<<hex::binary-size(6)>>) do
    case Base.decode16(hex, case: :mixed) do
      {:ok, <<r, g, b>>} -> [r, g, b]
      :error -> nil
    end
  end

  defp normalise_color(_) do
    nil
  end

  # IIIF quality — `:gray` ⇒ ensure an `Operations.Adjust{saturation: 0.0}`
  # is in the pipeline; `:bitonal` ⇒ ensure an `Operations.Threshold` (black
  # and white) is. `:default` / `:color` / `nil` are no-ops. Other
  # providers ignore the resulting ops if their URL grammar can't
  # carry them; for `:iiif`, this is what
  # `Image.Components.URL.iiif/2`'s quality detector reads.
  defp maybe_apply_iiif_quality(ops, nil) do
    ops
  end

  defp maybe_apply_iiif_quality(ops, :default) do
    ops
  end

  defp maybe_apply_iiif_quality(ops, :color) do
    ops
  end

  defp maybe_apply_iiif_quality(ops, :gray) do
    {existing_adjust, others} = pop_op(ops, Operations.Adjust)
    base = existing_adjust || %Operations.Adjust{}
    [%{base | saturation: 0.0} | others]
  end

  defp maybe_apply_iiif_quality(ops, :bitonal) do
    {_existing_threshold, others} = pop_op(ops, Operations.Threshold)
    [%Operations.Threshold{} | others]
  end

  defp pop_op(ops, module) do
    {match, rest} = Enum.split_with(ops, fn o -> o.__struct__ == module end)
    {List.first(match), rest}
  end

  # IIIF region — `:full` (or nil) is a no-op. `{:pixels, x, y, w, h}`
  # / `{:percent, x, y, w, h}` build an `Operations.Crop` op, IF that
  # struct exists in the loaded `image_plug`. When `Operations.Crop` is
  # not yet defined (Phase 2a of the IIIF rollout) this silently
  # drops the region — `Image.Components.URL.iiif/2`'s `iiif_region/1`
  # then emits `full`.
  defp maybe_prepend_region(ops, nil) do
    ops
  end

  defp maybe_prepend_region(ops, :full) do
    ops
  end

  defp maybe_prepend_region(ops, :square) do
    [%Operations.Crop{units: :square} | ops]
  end

  defp maybe_prepend_region(ops, {units, x, y, w, h}) do
    if Code.ensure_loaded?(Operations.Crop) do
      [struct(Operations.Crop, x: x, y: y, width: w, height: h, units: units) | ops]
    else
      ops
    end
  end

  defp url_options(assigns) do
    [
      source_path: assigns.src,
      source_prefix: assigns[:source_prefix],
      host: assigns.host,
      cloudinary_account: assigns.cloudinary_account,
      imagekit_endpoint: assigns.imagekit_endpoint,
      iiif_prefix: assigns[:iiif_prefix] || "/iiif/3",
      iiif_format: assigns[:iiif_format] || :jpeg,
      sign: assigns[:sign],
      sign_expires_at: assigns[:sign_expires_at]
    ]
  end

  # The `width` and `height` HTML attributes of the rendered
  # `<img>`. Both transform dimensions when given; otherwise the
  # missing one is derived from `:aspect_ratio`. Invalid values
  # are ignored rather than raised on.
  defp intrinsic_size(assigns) do
    width = positive_integer(assigns[:width])
    height = positive_integer(assigns[:height])
    ratio = normalise_aspect_ratio(assigns[:aspect_ratio])
    derive_size(width, height, ratio)
  end

  defp derive_size(nil, nil, _ratio) do
    {nil, nil}
  end

  defp derive_size(width, nil, nil) do
    {width, nil}
  end

  defp derive_size(nil, height, nil) do
    {nil, height}
  end

  defp derive_size(width, nil, ratio) do
    {width, max(round(width / ratio), 1)}
  end

  defp derive_size(nil, height, ratio) do
    {max(round(height * ratio), 1), height}
  end

  defp derive_size(width, height, _ratio) do
    {width, height}
  end

  defp positive_integer(value)
       when is_integer(value) and value > 0 and value <= @max_dimension do
    value
  end

  defp positive_integer(_value) do
    nil
  end

  defp normalise_aspect_ratio(ratio)
       when is_number(ratio) and ratio >= 1 / @max_dimension and ratio <= @max_dimension do
    ratio
  end

  defp normalise_aspect_ratio({width, height})
       when is_integer(width) and is_integer(height) and width > 0 and height > 0 and
              width <= @max_dimension and height <= @max_dimension do
    width / height
  end

  defp normalise_aspect_ratio(_ratio) do
    nil
  end

  # An explicit `srcset` wins and is emitted with the caller's
  # `sizes` as given. Otherwise a width-descriptor `srcset` is
  # generated from `:widths`, with a default `sizes` when the
  # caller gave none.
  defp srcset_and_sizes(assigns, url_options, width) do
    srcset = valid_text(assigns[:srcset])
    sizes = valid_text(assigns[:sizes])

    if is_nil(srcset) do
      {width_srcset(assigns, url_options), sizes || generated_sizes(assigns, width)}
    else
      {srcset, sizes}
    end
  end

  defp default_sizes(nil) do
    "100vw"
  end

  defp default_sizes(width) do
    "(min-width: #{width}px) #{width}px, 100vw"
  end

  # One `<url> <w>w` row per valid entry of `:widths`, ascending
  # and de-duplicated. Each row keeps the `width`:`height` ratio
  # when both are given and drops `dpr`, which a width descriptor
  # already accounts for. `nil` when there are no valid widths.
  defp width_srcset(assigns, url_options) do
    case valid_widths(assigns) do
      [] ->
        nil

      widths ->
        Enum.map_join(widths, ", ", fn row_width ->
          "#{srcset_row_url(assigns, row_width, url_options)} #{row_width}w"
        end)
    end
  end

  # Without a provider every row would be the same image.
  defp valid_widths(%{provider: provider} = assigns) when provider in @providers do
    assigns[:widths]
    |> valid_list([])
    |> Enum.filter(&positive_integer/1)
    |> Enum.uniq()
    |> Enum.sort()
  end

  defp valid_widths(_assigns) do
    []
  end

  defp srcset_row_url(assigns, row_width, url_options) do
    build_url(assigns.provider, srcset_row_pipeline(assigns, row_width), url_options)
  end

  # A fit that does not scale would show more or less of the image in each
  # row's box, so the row is the `src` image scaled to its width.
  defp srcset_row_pipeline(%{fit: fit, provider: provider} = assigns, row_width)
       when fit in @unscaled_fits and provider in @unscaled_providers do
    pipeline = build_pipeline(Map.put(assigns, :dpr, nil))

    %{
      pipeline
      | operations:
          pipeline.operations ++ [%Operations.Stage{}, %Operations.Resize{width: row_width}]
    }
  end

  # An image larger than the box would keep its size in every row. This fit
  # shows the whole image, so a resize to the row's width is the same one.
  defp srcset_row_pipeline(%{fit: :scale_up, provider: provider} = assigns, row_width)
       when provider in @unshrinking_providers do
    assigns
    |> Map.merge(%{width: row_width, height: nil, fit: :contain, dpr: nil})
    |> Map.merge(scaled_effects(assigns, row_width))
    |> build_pipeline()
  end

  defp srcset_row_pipeline(assigns, row_width) do
    base_width = positive_integer(assigns[:width])
    row_height = scaled_height(base_width, positive_integer(assigns[:height]), row_width)
    row_gravity = scaled_gravity(base_width, valid(:gravity, assigns[:gravity]), row_width)

    assigns
    |> Map.merge(%{width: row_width, height: row_height, gravity: row_gravity, dpr: nil})
    |> Map.merge(scaled_effects(assigns, row_width))
    |> build_pipeline()
  end

  # A blur and a sharpen are a sigma in the pixels of the resized image, so
  # they scale with it to look as they do in `src`.
  defp scaled_effects(assigns, row_width) do
    base_width = positive_integer(assigns[:width])

    Map.new([:blur, :sharpen], fn key ->
      {key, scaled_sigma(base_width, valid(key, assigns[key]), row_width)}
    end)
  end

  defp scaled_sigma(base_width, sigma, row_width)
       when is_integer(base_width) and is_number(sigma) do
    min(sigma, @max_sigma) * row_width / base_width
  end

  defp scaled_sigma(_base_width, sigma, _row_width) do
    sigma
  end

  # These two place a crop in the pixels of the resized image, so they
  # scale with it. The other gravities are relative, or in the source's
  # pixels.
  defp scaled_gravity(base_width, {form, x, y}, row_width)
       when is_integer(base_width) and form in [:crop_offset, :crop_center] do
    {form, div(x * row_width, base_width), div(y * row_width, base_width)}
  end

  defp scaled_gravity(_base_width, gravity, _row_width) do
    gravity
  end

  defp scaled_height(base_width, base_height, row_width)
       when is_integer(base_width) and is_integer(base_height) do
    max(round(row_width * base_height / base_width), 1)
  end

  defp scaled_height(_base_width, _base_height, _row_width) do
    nil
  end

  defp build_url(:cloudflare, pipeline, options) do
    URL.cloudflare(pipeline, options)
  end

  defp build_url(:cloudinary, pipeline, options) do
    URL.cloudinary(pipeline, options)
  end

  defp build_url(:imgix, pipeline, options) do
    URL.imgix(pipeline, options)
  end

  defp build_url(:imagekit, pipeline, options) do
    URL.imagekit(pipeline, options)
  end

  defp build_url(:iiif, pipeline, options) do
    URL.iiif(pipeline, options)
  end

  defp build_url(_provider, _pipeline, options) do
    valid_text(options[:source_path])
  end

  # The `type` of a `<source>`. `:auto` has none, as the provider chooses.
  defp mime(:auto) do
    nil
  end

  defp mime(:baseline_jpeg) do
    "image/jpeg"
  end

  defp mime(format) do
    "image/#{format}"
  end
end
