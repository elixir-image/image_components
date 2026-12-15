# Image.Components

Phoenix.Component wrappers (`<.image>` and `<.picture>`) that emit URLs in the documented URL grammars of four major image CDNs plus the [IIIF Image API 3.0](https://iiif.io/api/image/3.0/) standard:

* **Cloudflare Images** — `/cdn-cgi/image/<options>/<source>`.

* **Cloudinary** — `/<account>/image/upload/<options>/<source>`.

* **imgix** — `/<source>?<options>`.

* **ImageKit** — `/<endpoint>/tr:<options>/<source>`.

* **IIIF** — `/iiif/3/<id>/<region>/<size>/<rotation>/<quality>.<format>`.

Point the `host=` attribute at your real Cloudflare / Cloudinary / imgix / ImageKit account and the URLs `<.image>` produces hit those services directly. There is no Elixir-side image processing in the request path, no proxy server you have to run, and no operational dependency on the rest of the `elixir-image` libraries — just URL string construction in your render template, exactly like every other Phoenix.Component.

## Features

* **Five URL grammars** — Cloudflare Images, Cloudinary, imgix, ImageKit and IIIF Image API 3.0, from one attribute set.

* **`<.image>`, `<.picture>` and `<.iiif>`** — plain HTML output with no JavaScript; `<.picture>` adds per-format `<source>` rows and `<.iiif>` adds tile grids and viewer mounts.

* **Responsive images** — `widths` generates a width-descriptor `srcset` with a default `sizes`, and `width`, `height` and `aspect_ratio` set the `<img>` dimensions so layouts do not shift.

* **Signed URLs** — `sign` signs every emitted URL as Cloudinary, imgix and ImageKit specify, or with the `?sig=` HMAC that `image_plug` verifies.

* **Placeholders** — a blurred placeholder behind the image while it loads, built once with `Image.Components.Placeholder`.

* **Strict Content-Security-Policy support** — with a `nonce`, every bit of CSS the components need goes in a `<style nonce>` element, never an inline `style` attribute.

* **Safe on the render path** — an invalid attribute value is left out of the URL; the components never raise on one.

## Supported Elixir and OTP versions

`image_components` supports **Elixir 1.17** and later on **OTP 26** and later.

## Installation

```elixir
def deps do
  [
    {:image_components, "~> 0.5"}
  ]
end
```

That's the whole runtime requirement. `image_components` brings in `phoenix_live_view` (for the component machinery) and `image_plug` (for the canonical `Pipeline` IR struct that the URL builders consume — image_plug is *not* invoked at runtime, the struct is just a convenient data carrier shared with the server-side library).

If you also want to self-host the image-processing service — for development, for tests, or as your production origin — mount [`image_plug`](https://hex.pm/packages/image_plug) somewhere on your Phoenix endpoint and set `host=` accordingly. See [Local server in dev, native CDN in prod](https://hexdocs.pm/image_components/environments.html) for the recipe. The components don't care whether the URL ends up at the real CDN's edge or at your own `image_plug` mount; both speak the same URL grammar. Root the plug's file resolver at your uploads directory rather than the whole static folder, and set `source_prefix="/uploads"` so that `src="/uploads/cat.jpg"` reaches it as `cat.jpg`.

## Quick start

In a LiveView or function component:

```elixir
defmodule MyAppWeb.PageLive do
  use MyAppWeb, :live_view
  import Image.Components

  def render(assigns) do
    ~H"""
    <.image
      src="/uploads/cat.jpg"
      provider={:cloudflare}
      width={600}
      fit={:cover}
      format={:webp}
      quality={80}
    />

    <.picture
      src="/uploads/cat.jpg"
      provider={:cloudflare}
      formats={[:avif, :webp]}
      width={600}
    />
    """
  end
end
```

The components render plain HTML (`<img>` and `<picture>`); the only "magic" is that `src=` (or each `<source srcset=>`) is built by `Image.Components.URL.<provider>/2`. There is no JavaScript and no LiveView-specific behaviour.

## Use it directly with your CDN account

```heex
<.image
  src="/cat.jpg"
  provider={:cloudflare}
  host="https://your-zone.example.com"
  width={600}
  fit={:cover}
  format={:webp}
  quality={80}
/>
```

That's it — the rendered `<img src="…">` URL is the one Cloudflare itself parses and transforms. The host is your own domain on Cloudflare, with transformations enabled for its zone. Same template against any of the four providers; just change `provider=` and `host=`.

## Required configuration per provider

Each CDN needs a `provider=` and a `host=`. Two providers also need an account/endpoint segment in the URL path; the components default both to `"demo"` (a public test account on each service) so the quick-start examples Just Work, but you'll override them once you point at your own account.

| Provider | `provider=` | `host=` (your CDN's edge) | Account segment attribute |
|---|---|---|---|
| **Cloudflare Images** | `:cloudflare` | `"https://your-zone.example.com"` (your domain on Cloudflare) | n/a — the zone is the host |
| **Cloudinary** | `:cloudinary` | `"https://res.cloudinary.com"` | `cloudinary_account="<your-cloud-name>"` |
| **imgix** | `:imgix` | `"https://<your-source>.imgix.net"` | n/a — the source is in the host |
| **ImageKit** | `:imagekit` | `"https://ik.imagekit.io"` | `imagekit_endpoint="<your-endpoint>"` |
| **IIIF** | `:iiif` | `"https://iiif.example.org"` (your IIIF server's base) | `iiif_prefix="/iiif/3"` (the version prefix the server publishes; default `"/iiif/3"`) |

Images uploaded to Cloudflare Images and served from `imagedelivery.net` have a different URL, `https://imagedelivery.net/<account-hash>/<image-id>/<variant>`, which this library does not write.

A typical app sets these via `Application` config so render templates stay clean:

```elixir
# config/runtime.exs
config :my_app, :image_cdn,
  provider:           :cloudinary,
  host:               System.fetch_env!("CDN_HOST"),
  cloudinary_account: System.fetch_env!("CLOUDINARY_CLOUD_NAME")
```

…and read it in a thin per-app wrapper component:

```elixir
defmodule MyAppWeb.Components.Image do
  use Phoenix.Component
  import Image.Components, only: [image: 1]

  attr :src, :string, required: true
  attr :rest, :global, include: ~w(width height fit gravity dpr face_zoom format
                                    quality blur sharpen brightness contrast
                                    saturation gamma vignette tint alt class srcset
                                    sizes loading decoding)

  def img(assigns) do
    cdn = Application.fetch_env!(:my_app, :image_cdn)
    assigns = assign(assigns,
      provider: cdn[:provider],
      host: cdn[:host],
      cloudinary_account: cdn[:cloudinary_account] || "demo",
      imagekit_endpoint:  cdn[:imagekit_endpoint]  || "demo"
    )

    ~H"""
    <.image
      src={@src}
      provider={@provider}
      host={@host}
      cloudinary_account={@cloudinary_account}
      imagekit_endpoint={@imagekit_endpoint}
      {@rest}
    />
    """
  end
end
```

Then everywhere else in your app:

```heex
<.img src="/cat.jpg" width={600} fit={:cover} alt="A cat" />
```

The full per-environment recipe (different `host=` in dev/test/prod, conditionally mounting `image_plug` for local development) is in the [environments guide](https://hexdocs.pm/image_components/environments.html).

## Signed URLs

An `image_plug` endpoint that is open to the public should require signed URLs, so that nobody can ask it for arbitrary transforms. Pass the same keys the plug verifies with as `sign`, and every URL the component emits is signed, `srcset` rows included:

```heex
<.image
  src="/cat.jpg"
  provider={:cloudflare}
  host="/img"
  width={600}
  sign={Application.fetch_env!(:my_app, :image_signing_keys)}
  sign_expires_at={DateTime.add(DateTime.utc_now(), 1, :day)}
/>
```

On Cloudflare and IIIF the signature is the `?sig=` HMAC that the plug's own `:signing` option checks. It covers everything after the origin, so a path `host` such as `/img` (where `image_plug` is mounted) is included, as the plug expects.

On Cloudinary, imgix and ImageKit, `sign` writes the vendor's own signature, for an account that restricts unsigned URLs or an `image_plug` endpoint in its place. The key is the one the vendor gives you:

| Provider | Key | Signature |
|---|---|---|
| **Cloudinary** | API secret | `s--…--` after `upload`, the SDKs' long SHA-256 signature; no expiry |
| **imgix** | The source's secure URL token | `s=`, an MD5 digest; `sign_expires_at` is `expires=` |
| **ImageKit** | Private API key | `ik-s=`, an HMAC-SHA1; `sign_expires_at` is `ik-t=` |

An `image_plug` endpoint checks these three with the `:signing` option of the *provider*. The plug's own `:signing` looks only for `?sig=`, so it refuses them. ImageKit does not sign the endpoint segment, so its provider also needs the `:endpoint` your URLs have, which is the component's `imagekit_endpoint` (`"demo"` by default):

```elixir
# router.ex
forward "/img", Image.Plug, otp_app: :my_app

# config/runtime.exs
image_signing_keys = [System.fetch_env!("IMAGE_SIGNING_KEY")]

config :my_app, image_signing_keys: image_signing_keys

config :my_app, Image.Plug,
  provider:
    {Image.Plug.Provider.ImageKit,
     endpoint: "demo", signing: %{keys: image_signing_keys, required?: true}},
  source_resolver: {Image.Plug.SourceResolver.File, root: "/var/lib/images"}
```

Cloudflare has no signature for `/cdn-cgi/image/` URLs, and ignores `sig`. Keep the keys in runtime configuration, not in templates. A `sign` value that is not a non-empty list of non-empty strings leaves the URLs unsigned, which a plug that requires signatures refuses. `Image.Components.URL.sign/3` signs a URL built by hand.

## Placeholders

`placeholder` shows a tiny blurred version of the image behind the `<img>` while it loads. Build it once, when the image is uploaded, and store it with the image's other metadata:

```elixir
iex> {:ok, placeholder} = Image.Components.Placeholder.from_image("priv/static/uploads/cat.jpg")
iex> String.starts_with?(placeholder, "data:image/webp;base64,")
true
```

Or from a stored [BlurHash](https://blurha.sh):

```elixir
iex> {:ok, placeholder} = Image.Components.Placeholder.from_blurhash("LSFO}q_3V@M{%%%NWAaxxvf5n}t8", width: 32, height: 20)
iex> String.starts_with?(placeholder, "data:image/webp;base64,")
true
```

Then pass it, with the page's Content-Security-Policy nonce if it has one:

```heex
<.image src="/uploads/cat.jpg" provider={:cloudflare} width={600} placeholder={@placeholder} nonce={@csp_nonce} />
```

With a `nonce`, the component emits a `<style nonce="…">` element that sets the placeholder as the background of a generated class, so a policy that refuses inline `style` attributes still shows it; the policy's `img-src` must allow `data:`. Without a `nonce`, the background goes in the `<img>`'s `style` attribute.

## URLs without rendering

If you only need URLs, skip the components and call the projector directly:

```elixir
iex> alias Image.Components.URL
iex> alias Image.Plug.Pipeline
iex> alias Image.Plug.Pipeline.Operations
iex> pipeline = %Pipeline{
...>   operations: [%Operations.Resize{width: 600, fit: :cover, gravity: :face}],
...>   output: %Operations.Format{type: :webp, quality: 80}
...> }
iex> URL.cloudflare(pipeline, source_path: "/cat.jpg", host: "/img")
"/img/cdn-cgi/image/width=600,fit=cover,gravity=face,format=webp,quality=80/cat.jpg"
```

## Provider semantic differences

Adjust effects (`brightness`, `contrast`, `saturation`, `gamma`) have one IR — multipliers where `1.0` = no change — but the four CDNs encode them differently:

* **Cloudflare** takes the raw multiplier directly: `contrast=1.4`. It ignores a `brightness` or `contrast` of `0`, so that is written as `0.001`.

* **Cloudinary** and **imgix** take centred percentages in `-100..100`: `e_saturation:40` / `sat=40` (both equivalent to `1.4`), so a contrast or saturation above `2.0` is written as `2.0`. Cloudinary's brightness starts at `-99` and its gamma runs from `-50` to `150`. Cloudinary applies one effect per component, so each further one is chained: `w_300,e_brightness:40/e_saturation:50`. Its contrast is a curve between 0.5 and 2, so `contrast={1.4}` is `e_contrast:63`, where imgix's is `con=40`. imgix's brightness adds to each value rather than multiplying it, so it is written at half the percentage, which is the same at mid-grey: `brightness={1.4}` is `bri=20`. Its gamma runs the other way on a scale of its own, so `gamma={1.4}`, which lightens, is `gam=-17`. A saturation of `0` is Cloudinary's `e_grayscale`, which is close to the grey the other CDNs give, where its `e_saturation:-100` is far from it.

* **ImageKit** has no parameterised brightness/contrast/saturation/gamma in its URL grammar — only an unparameterised `e-contrast` toggle. The IR multiplier cannot be faithfully expressed and is silently dropped. No approximation is performed; the resulting URL is what ImageKit can carry.

`blur` and `sharpen` are a sigma, written on each CDN's own scale so that it is about as strong on each: `blur={5.0}` is Cloudflare `blur=9`, Cloudinary `e_blur:425`, imgix `blur=43` and ImageKit `bl-5`, and `sharpen={1.5}` is `sharpen=1.5`, `e_sharpen:150`, `sharp=30` and `e-sharpen-2`.

Gravity differs too. Cloudflare has no corner names, so the corner gravities become positions (`gravity=1x0` for `:north_east`). Each finer gravity reaches one provider: `{:xy, x, y}`, the crop's position as a fraction of the slack, reaches Cloudflare (`gravity=0.25x0.75`); `{:focal, x, y}`, a relative focal point the crop centres on, reaches imgix (`fp-x`/`fp-y`); and `{:pixel, x, y}`, a focal point in source pixels, reaches Cloudinary (`g_xy_center`). Cloudinary takes that one, `:auto` and `:face` only with a fit that crops (`:cover`, `:crop`, `:aspect_crop` and `:extract`), so with any other they are left out. Where no face is found, a `:face` crop takes the resize's `:face_fallback` gravity, the centre by default: Cloudinary writes it as `g_face:center` (or `g_face:auto`, `g_face:xy_center`, or plain `g_face` for north) and imgix as `crop=faces,top` and the like. ImageKit takes none of them: it places a crop by pixels instead, `{:crop_offset, x, y}` for its top-left corner (`x-`/`y-`) and `{:crop_center, x, y}` for its centre (`xc-`/`yc-`), in the resized image or, with `fit={:extract}`, the original. A provider that cannot express a gravity centres the crop.

Each fit keeps Cloudflare's meaning wherever the provider can express it: `:contain` may enlarge, `:scale_down` and `:crop` never do, and `:cover`, `:pad` and `:squeeze` fill the box. Cloudinary's `:crop` is `c_lfill` and its `:extract` is `c_crop` (placed by `{:crop_offset, x, y}` as `x_`/`y_`). `:aspect_crop` crops to the box's aspect ratio without enlarging: Cloudflare `fit=aspect-crop` and imgix `fit=min`, which is also imgix's nearest `:crop`. ImageKit has no cover that never enlarges, so its `:crop` and `:aspect_crop` are a `:cover`. A fit Cloudinary lacks is written as `c_fit`, since its default stretches. IIIF cannot crop or pad, so its `:cover`, `:crop`, `:pad`, `:extract` and `:aspect_crop` fit the whole image within the box.

Four fits separate the ways a provider scales: `:scale_up` enlarges only an image smaller than the box (Cloudflare `fit=scale-up`, Cloudinary `c_mfit`); `:pad_scale_down` fits without enlarging and pads (Cloudinary `c_lpad`, imgix `fit=fillmax`); `:pad_unscaled` pads without scaling (Cloudinary `c_mpad`); and `:pad_extract` never scales and keeps the box, padding where the image is smaller and cutting a section, placed by `gravity`, where it is larger (ImageKit `cm-pad_extract`, Cloudinary a `c_crop` then `c_mpad` as two stages; the other CDNs write their nearest pad, which pads a smaller image the same way; with only a `width` or a `height` it is a plain resize). `:pad_extend` fits the image and fills the rest of the box by repeating its edge pixels (imgix `fit=clamp`; the other CDNs pad with a colour instead). Cloudflare's `fit=pad` enlarges a smaller image before padding, so it is `:pad`, and the nearest `:pad_scale_down`. ImageKit has no enlarge-only fit or pad that never enlarges: its `:scale_up` is a contain, its `:pad_scale_down` a `:pad`, and its `:pad_unscaled` is `cm-pad_extract`, which cuts a larger image rather than grow the canvas.

A pad is white unless a colour is given, by `background` or the resize's own `:background`. imgix pads only when given a colour, so its pads carry `fill=solid&fill-color=FFFFFF`, and Cloudinary's carry `b_white`, since it otherwise pads with transparency.

ImageKit has two more: `:outside` scales to cover the box without cropping (`c-at_least`) and `:extract` cuts the box from the original without resizing (`cm-extract`).

Similarly: `vignette` survives only into Cloudinary (`e_vignette:N`); `tint` survives only into imgix (`monochrome=<hex>`). The other CDNs drop these silently.

## Provider feature gaps

| IR op | Cloudflare | Cloudinary | imgix | ImageKit | IIIF |
|---|---|---|---|---|---|
| `Resize` | ✓ | ✓ | ✓ (`:crop` ≈ `fit=min`) | ✓ (`:crop` enlarges) | ✓ (no crop or pad) |
| `Format` | ✓ | ✓ | ✓ | ✓ | ✓ (`:auto` falls back) |
| Progressive JPEG | ≈ | ✓ | ✓ | ✓ | — |
| Baseline JPEG | ✓ | ✓ | ≈ | ✓ | ✓ |
| JPEG XL | — | ✓ | ✓ | — | — |
| Compass `gravity` | ✓ | ✓ | ✓ | ✓ | — |
| `{:xy, x, y}` gravity | ✓ | — | — | — | — |
| `{:focal, x, y}` gravity | — | — | ✓ | — | — |
| `{:pixel, x, y}` gravity | — | ✓ | — | — | — |
| `{:crop_offset}`, `{:crop_center}` gravity | — | — | — | ✓ | — |
| `:aspect_crop` fit | ✓ | ≈ (`c_lfill`) | ✓ | — | — |
| `:extract` fit | — | ✓ | — | ✓ | — |
| `:outside` fit | — | — | — | ✓ | — |
| `:scale_up` fit | ✓ | ✓ | — | — | — |
| `:pad_scale_down` fit | ≈ | ✓ | ✓ | — | — |
| `:pad_unscaled` fit | — | ✓ | — | ≈ | ✓ (`max`) |
| `:pad_extract` fit | ≈ | ✓ (two stages) | ≈ | ✓ | ≈ (`max`) |
| `:pad_extend` fit | ≈ | ≈ | ✓ | ≈ | — |
| `Adjust` | ✓ (raw mult.) | ✓ (centred) | ✓ (centred) | — | gray only |
| `Blur` | ✓ | ✓ | ✓ | ✓ | — |
| `Sharpen` | ✓ | ✓ | ✓ | ✓ | — |
| `Vignette` | — | ✓ | — | — | — |
| `Tint` | — | — | ✓ (mono only) | — | — |
| `Rotate` | ✓ (quarter turns) | ✓ | ✓ (zooms to the frame) | ✓ | ✓ |
| `Orientation` | — | ✓ (`1` only, `a_ignore`) | ✓ (`orient`) | — | — |
| `Trim` | ✓ | ✓ | ✓ | ✓ | — |
| `Background` | ✓ | ✓ | ✓ | ✓ | — |
| `face_zoom` | ✓ | ✓ | — | ✓ | — |
| `Crop` | — | — | — | — | ✓ |
| `Threshold` | — | — | — | — | ✓ (→ bitonal) |

✓ is the same result, ≈ the nearest the grammar has, and — is not written. **IIIF** is the only entry that actually expresses sub-region cropping in URL form (`region` segment); CDN providers express crop indirectly via fit modes.

The URL builders write no other op, even for a CDN that has it: `Border`, `Rounded`, `Flip`, `Draw` (overlays), `DropShadow`, `Sepia`, `Pixelate`, `PixelateFaces`, `Opacity`, `Fade`, `ReplaceColor`, `Colorspace`, `IccTransform`, `Enhance` and `Segment`, nor ImageKit's `e-contrast` and `e-grayscale`. The components have no attributes for them, but `image_plug` reads many of them, so a pipeline it parsed from a URL loses them when `Image.Components.URL` writes it back.

## Components

### `<.image>`

Renders a single `<img>` whose `src` is the projected URL. `width` and `height` also become the `<img>`'s own attributes (with `aspect_ratio` filling in a missing one), and `widths` generates a width-descriptor `srcset` with a default `sizes`.

```heex
<.image
  src="/uploads/cat.jpg"
  provider={:cloudflare}
  host="/img"
  width={600}
  height={400}
  fit={:cover}
  gravity={:face}
  face_zoom={0.6}
  format={:webp}
  quality={80}
  blur={2.5}
  brightness={1.1}
  contrast={1.2}
  alt="A cat"
  class="rounded-lg"
/>
```

See `Image.Components.image/1` for the full attribute reference.

### `<.picture>`

Renders a `<picture>` with one `<source srcset=>` per format in `:formats` (default `[:avif, :webp]`, or none on IIIF) plus a fallback `<img>`.

```heex
<.picture
  src="/uploads/cat.jpg"
  provider={:cloudflare}
  formats={[:avif, :webp]}
  width={1200}
  fit={:cover}
/>
```

See `Image.Components.picture/1` for the full attribute reference.

## Adding a new CDN provider

A provider is a single function from `Image.Plug.Pipeline.t()` plus an options keyword list to a URL string. To add a new CDN — say [Bunny.net Image Optimizer](https://bunny.net/optimizer/), or an internal one — write a module with one public function per CDN you support, mirroring `Image.Components.URL`:

```elixir
defmodule MyApp.URL do
  alias Image.Plug.Pipeline
  alias Image.Plug.Pipeline.Operations

  @spec bunny(Pipeline.t(), keyword()) :: String.t()
  def bunny(%Pipeline{} = pipeline, options \\ []) do
    query = pipeline |> bunny_options() |> URI.encode_query()
    source = Keyword.get(options, :source_path, "/sample.jpg")
    host = Keyword.get(options, :host, "")

    if query == "" do
      "#{host}#{source}"
    else
      "#{host}#{source}?#{query}"
    end
  end

  defp bunny_options(pipeline) do
    resize = Enum.find(pipeline.operations, &match?(%Operations.Resize{}, &1))
    output = pipeline.output

    []
    |> opt("width",  resize && resize.width)
    |> opt("height", resize && resize.height)
    |> opt("aspect_ratio", resize && resize.fit && bunny_fit(resize.fit))
    |> opt("quality", output && output.quality)
    # …add per-op tokens as you support them.
  end

  defp opt(acc, _key, nil) do
    acc
  end

  defp opt(acc, key, value) do
    acc ++ [{key, to_string(value)}]
  end

  defp bunny_fit(:cover) do
    "1:1"
  end

  defp bunny_fit(_fit) do
    nil
  end
end
```

Then expose it through your own component, or extend the `<.image>` you wrap in your app:

```elixir
defp build_url(:bunny, pipeline, options) do
  MyApp.URL.bunny(pipeline, options)
end

defp build_url(provider, pipeline, options) do
  apply(Image.Components.URL, provider, [pipeline, options])
end
```

The provider behaviour is *informal* — there is no `@behaviour` to implement. Each builder takes `(pipeline, options)` and returns a string; the components dispatch on the `provider=` atom. Keep your builder in your app's namespace if it's app-specific, or release it as a small companion package that depends on `image_components` for the IR types and adds `<provider>/2` to the surface.

When the new CDN's URL grammar can't faithfully express an IR op, drop it silently — every shipped builder does the same. Don't approximate; the provider you pick should be the contract, and the URL it produces should be the truth of what that CDN can carry.

If your new CDN warrants two-way compatibility (URL parsing as well as URL building) so the in-process `image_plug` can serve it during development, the parser side lives in [`image_plug`](https://hex.pm/packages/image_plug) — see its provider modules for examples of the inverse mapping.

## Documentation

* [Usage](https://hexdocs.pm/image_components/usage.html) — `<.image>` and `<.picture>` walk-through, host/mount configuration, face-aware crops, per-CDN encoding of adjust effects, vignette and tint, `<.picture>` content negotiation, pre-computing pipelines.

* [Responsive `<picture>` patterns](https://hexdocs.pm/image_components/responsive.html) — format negotiation, density (1×/2×/3×), width-based `srcset` + `sizes`, art direction with `<source media>`, and how to compose them. Includes worked recipes for each pattern as app-specific wrapper components.

* [IIIF Image API 3.0](https://hexdocs.pm/image_components/iiif.html) — the fifth provider, `:iiif`. URL grammar, the `region=` and `iiif_quality=` IIIF-specific attributes, server-prefix conventions, and the conformance limits IIIF imposes (no effects, no cropping or padding fit, no per-channel adjust).

* [Local server in dev, native CDN in prod](https://hexdocs.pm/image_components/environments.html) — recipe for running an in-process `image_plug` in development and test, then pointing at the real Cloudflare / Cloudinary / imgix / ImageKit edge in production.

For source resolution (file vs HTTP vs S3 vs custom), see [`image_plug`'s sources guide](https://hexdocs.pm/image_plug/sources.html).

The full API reference is on [HexDocs](https://hexdocs.pm/image_components).

## Testing

The test suite has four layers, each at a different point on the speed/coverage trade-off.

* **Default suite** (`mix test`) — unit tests for `Image.Components.URL` and `build_pipeline/1`, plus property-based **round-trip tests** that project a generated `Pipeline` to a URL via this library and parse it back via the matching `image_plug` provider. Catches projector/parser drift inside the codebase. Fast (~2 s), no external dependencies. Tagged `:round_trip`.

* **Cross-SDK validation** (`mix test --include cross_sdk`) — for each canonical intent, builds the URL via `Image.Components.URL` AND via the official vendor SDK (Cloudinary, imgix, ImageKit), then compares as token / parameter sets (order-independent, SDK-tracking parameters filtered out). Confirms our URL grammar matches what the vendors themselves emit. Requires Node + an `npm install` in `test/support/cross_sdk/`. Cloudflare is not covered — Cloudflare doesn't ship a first-party URL builder.

* **Live CDN integration** (`mix test --include live_cdn`) — fetches the URL from the real Cloudinary / imgix / ImageKit public demo endpoints and Cloudflare's documentation site and asserts the response is an image of approximately the requested dimensions. Highest-confidence verification; the actual edge service rendering our URLs. Slow (~3 s, network-dependent) and tagged `:live_cdn` so it doesn't run in normal `mix test`.

* **Live IIIF integration** (`mix test --include live_iiif`) — the same against two public IIIF servers, iiif.io's reference server and the Internet Archive's.

For the cross-SDK suite, install the Node helper deps once:

```bash
cd test/support/cross_sdk && npm install
mix test --include cross_sdk
```

Run every layer together:

```bash
mix test --include cross_sdk --include live_cdn --include live_iiif
```

## Playground

[`image_playground`](https://github.com/elixir-image/image_playground) is a Phoenix LiveView app that drives this library and the four provider mounts in `image_plug`. Drop an image, tweak transforms with sliders, and watch the four CDN URLs and the equivalent HEEx call update live next to a rendered preview.

## Acknowledgements

The shape of this library — the multi-CDN URL projector, the `<.image>` / `<.picture>` markup pair, `<.picture>`'s per-format `<source>` fallback, the cross-host `:host` option, and the art-direction recipes in the [responsive guide](https://hexdocs.pm/image_components/responsive.html) — is modelled on [**unpic**](https://unpic.pics) by [Matt Kane](https://github.com/ascorbic), a framework-agnostic responsive-image JavaScript library that pioneered most of these ideas in the JS ecosystem. If you're working on the JS side, look there first.

## License

Apache-2.0; see [LICENSE.md](https://github.com/elixir-image/image_components/blob/v0.5.0/LICENSE.md).
