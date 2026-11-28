defmodule Image.Components.IIIF do
  @moduledoc """
  IIIF Image API 3.0-specific Phoenix components.

  `<.image provider={:iiif}>` covers the static-thumbnail case —
  it emits a single `<img>` whose `src` is built by
  `Image.Components.URL.iiif/2`. This module covers the IIIF
  fundamentals that don't fit the cross-provider component shape:

    * **`:static` mode** — same as `<.image provider={:iiif}>`,
      but lives here for symmetry with the other modes. Renders a
      single `<img>`.

    * **`:tiles` mode** — emits a CSS grid of `<img>` tiles at a
      chosen scale factor. No JavaScript. Useful for high-resolution
      static layouts (atlases, scanned documents) where the tile
      structure of the IIIF source maps cleanly onto a fixed-size
      grid.

    * **`:viewer` mode** — emits a `<div>` carrying
      `data-iiif-info-url=…`, ready for a JavaScript deep-zoom
      viewer (OpenSeadragon, Mirador, Leaflet-IIIF) to mount into.
      A static fallback `<img>` lives inside the div for the
      no-JS / loading-state case.

  Use this module when your image source is IIIF-compliant *and*
  you need tiling or viewer mounting. For thumbnails, use the
  generic `<.image provider={:iiif}>` from `Image.Components`.

  ## Usage

      defmodule MyAppWeb.GalleryLive do
        use MyAppWeb, :live_view
        import Image.Components.IIIF

        def render(assigns) do
          ~H\"\"\"
          <%!-- Static thumbnail --%>
          <.iiif src="/cat.jpg" host="https://iiif.example.org" width={400} />

          <%!-- Tile grid for a 4096×4096 source at scale factor 2 --%>
          <.iiif
            src="/atlas.jpg"
            host="https://iiif.example.org"
            mode={:tiles}
            source_width={4096}
            source_height={4096}
            tile_width={512}
            scale_factor={2}
          />

          <%!-- Deep-zoom viewer mount --%>
          <.iiif
            src="/portrait.jpg"
            host="https://iiif.example.org"
            mode={:viewer}
            width={800}
            height={600}
            phx-hook="OpenSeadragon"
            id="viewer-1"
          />
          \"\"\"
        end
      end

  See [the IIIF guide](https://hexdocs.pm/image_components/iiif.html)
  for the per-mode walkthrough and the JavaScript-viewer wiring
  recipe.
  """

  use Phoenix.Component

  alias Image.Components.Style
  alias Image.Components.URL
  alias Image.Plug.Pipeline
  alias Image.Plug.Pipeline.Ops

  @default_tile_size 512
  @default_viewer_width 800
  @default_viewer_height 600

  # A tile grid larger than this renders as `:static` instead, so a
  # huge source size or a tiny tile cannot build an unbounded page.
  @max_tiles 1_024

  @doc """
  Renders an IIIF image. See the moduledoc for mode descriptions.

  ### Attributes

  Common to all modes:

  * `src` — the IIIF identifier path. Required.

  * `host` — the IIIF server's host (e.g. `\"https://iiif.example.org\"`).
    Defaults to `\"\"`.

  * `iiif_prefix` — the server's IIIF version prefix segment.
    Defaults to `\"/iiif/3\"`.

  * `mode` — `:static` (default), `:tiles`, or `:viewer`.

  * `source_prefix` — a leading path removed from `src` before it
    becomes the IIIF identifier, in every mode; see
    `Image.Components.image/1`. Optional.

  * `nonce` — the page's Content-Security-Policy nonce. `:tiles`
    and `:viewer` size their elements with CSS; with a `nonce` the
    rules go in a `<style nonce="…">` element under a generated
    class, so a policy that refuses inline `style` attributes
    (`style-src-attr 'none'`) still applies them. Without one they
    go in `style` attributes. Optional.

  * `sign` — a non-empty list of secret keys. The static `<img>`,
    every tile URL and the viewer's fallback `<img>` are signed
    with the first key (the `?sig=` HMAC that `Image.Plug.Signing`
    verifies). The viewer's `data-iiif-info-url`, and the tile
    URLs a JavaScript viewer builds from it, cannot be signed
    here, so a server that requires signatures cannot serve
    viewer mode. Any other value leaves the URLs unsigned.
    Optional.

  * `sign_expires_at` — a `DateTime` or unix-seconds integer at
    which the signatures expire. Optional.

  Static mode uses every per-transform attribute that
  `Image.Components.image/1` accepts (`width`, `height`, `fit`,
  `region`, `iiif_quality`, `format`, …) — see that component's docs.

  Tile mode (`mode={:tiles}`):

  * `source_width`, `source_height` — the source image's pixel
    dimensions, *required*. (Discover them from `info.json` if you
    don't have them — the discovery step is out of scope here.)
    When either is missing or not a positive integer, or the grid
    would have more than #{@max_tiles} tiles, the component renders
    as `:static` instead.

  * `tile_width` — pixel width of each rendered tile. Defaults to
    `512` (the IIIF Image API 3.0 default tile size). Pass the
    server's actual `tiles[0].width` from `info.json` for tightest
    cache alignment with the server's pre-computed tiles.

  * `tile_height` — defaults to `tile_width` (square tiles).

  * `scale_factor` — integer; the tiles cover `tile_width *
    scale_factor` source pixels each, rendered at `tile_width`.
    `1` is full resolution. Higher = more pixels per tile, fewer
    tiles total. Defaults to `1`.

  An invalid `tile_width`, `tile_height` or `scale_factor` (not a
  positive integer) falls back to its default.

  * `format`, `iiif_quality` — applied to every tile URL. Default
    `:jpeg` and `:default`.

  Viewer mode (`mode={:viewer}`):

  * `width`, `height` — pixel size of the viewer container. CSS
    pixels. Defaults to `800` × `600`, which also replace a value
    that is not a positive integer.

  * `viewer` — informational atom passed through as
    `data-iiif-viewer="…"` so a JS hook can dispatch on viewer
    family. Defaults to `:openseadragon`. Other common values:
    `:mirador`, `:leaflet`.

  * `fallback_size` — width passed to the static fallback `<img>`
    inside the viewer div. Shown before JS mounts. Defaults to
    `800`; a value that is not a positive integer is replaced by
    the viewer `width`.

  * Any `phx-hook=…`, `id=…`, `class=…`, or other HTML attributes
    pass through to the outer `<div>` via `:rest`.

  ### Returns

  * Renders an `<img>` (static), a wrapper `<div>` containing
    a CSS grid of `<img>` tiles (tiles), or a wrapper `<div>`
    with viewer-mount data attributes plus a fallback `<img>`
    (viewer).

  """
  attr(:src, :string, required: true)
  attr(:host, :string, default: "")
  attr(:iiif_prefix, :string, default: "/iiif/3")
  attr(:mode, :atom, values: [:static, :tiles, :viewer], default: :static)

  # Static-mode attrs (shared with <.image>).
  attr(:width, :integer, default: nil)
  attr(:height, :integer, default: nil)
  attr(:fit, :atom, default: nil)
  attr(:region, :any, default: nil)
  attr(:iiif_quality, :atom, values: [:default, :color, :gray, :bitonal, nil], default: nil)
  attr(:format, :atom, default: nil)
  attr(:iiif_format, :atom, default: :jpeg)

  # Tiles-mode attrs.
  attr(:source_width, :integer, default: nil)
  attr(:source_height, :integer, default: nil)
  attr(:tile_width, :integer, default: 512)
  attr(:tile_height, :integer, default: nil)
  attr(:scale_factor, :integer, default: 1)

  attr(:source_prefix, :string, default: nil)
  attr(:nonce, :string, default: nil)
  attr(:sign, :list, default: nil)
  attr(:sign_expires_at, :any, default: nil)

  # Viewer-mode attrs.
  attr(:viewer, :atom, default: :openseadragon)
  attr(:fallback_size, :integer, default: 800)

  attr(:rest, :global,
    include: ~w(alt class id loading decoding fetchpriority phx-hook phx-update style)
  )

  def iiif(%{mode: :tiles} = assigns) do
    render_tiles(assigns)
  end

  def iiif(%{mode: :viewer} = assigns) do
    render_viewer(assigns)
  end

  # `:static`, and any `mode` other than `:tiles` or `:viewer`.
  def iiif(assigns) do
    render_static(assigns)
  end

  # ── :static ─────────────────────────────────────────────────────

  defp render_static(assigns) do
    pipeline = build_static_pipeline(assigns)

    assigns =
      assign(
        assigns,
        :__src,
        URL.iiif(
          pipeline,
          [
            source_path: assigns.src,
            source_prefix: assigns.source_prefix,
            host: assigns.host,
            iiif_prefix: assigns.iiif_prefix,
            iiif_format: assigns.iiif_format
          ] ++ signing_options(assigns)
        )
      )

    ~H"""
    <img src={@__src} {@rest} />
    """
  end

  defp build_static_pipeline(assigns) do
    resize_fields =
      [
        width: assigns[:width],
        height: assigns[:height],
        fit: assigns[:fit]
      ]
      |> Enum.reject(fn {_k, v} -> is_nil(v) end)

    format_fields =
      [type: assigns[:format]]
      |> Enum.reject(fn {_k, v} -> is_nil(v) end)

    ops =
      []
      |> maybe_prepend_resize(resize_fields)
      |> maybe_prepend_quality(assigns[:iiif_quality])
      |> maybe_prepend_region(assigns[:region])

    output =
      case format_fields do
        [] -> nil
        fs -> struct(Ops.Format, fs)
      end

    %Pipeline{ops: ops, output: output}
  end

  defp maybe_prepend_resize(ops, []), do: ops
  defp maybe_prepend_resize(ops, fs), do: [struct(Ops.Resize, fs) | ops]

  defp maybe_prepend_quality(ops, nil), do: ops
  defp maybe_prepend_quality(ops, :default), do: ops
  defp maybe_prepend_quality(ops, :color), do: ops

  defp maybe_prepend_quality(ops, :gray) do
    [%Ops.Adjust{saturation: 0.0} | ops]
  end

  defp maybe_prepend_quality(ops, :bitonal) do
    [%Ops.Posterize{levels: 2} | ops]
  end

  defp maybe_prepend_region(ops, nil), do: ops
  defp maybe_prepend_region(ops, :full), do: ops

  defp maybe_prepend_region(ops, {units, x, y, w, h}) when units in [:pixels, :percent] do
    if Code.ensure_loaded?(Ops.Crop) do
      [struct(Ops.Crop, x: x, y: y, width: w, height: h, units: units) | ops]
    else
      ops
    end
  end

  defp maybe_prepend_region(ops, _), do: ops

  # ── :tiles ──────────────────────────────────────────────────────
  #
  # IIIF tile URLs follow a per-region/per-size template:
  #
  #   {base}/{x},{y},{rw},{rh}/{w},{h}/0/{quality}.{format}
  #
  # where (x, y, rw, rh) is the region in source pixels,
  # (w, h) is the rendered tile size, and the rendered tile is a
  # downscaled view of the region: rw == w * scale_factor.
  #
  # The grid is built top-to-bottom, left-to-right; the last tile
  # in each row/column is clipped to whatever source pixels are
  # left, so the bottom-right tile is typically smaller than the
  # rest. The renderer doesn't pad — the grid mirrors the source
  # aspect.

  defp render_tiles(assigns) do
    case tile_layout(assigns) do
      {:ok, layout} -> render_tile_grid(assigns, layout)
      :error -> render_static(assigns)
    end
  end

  # The grid's dimensions, or `:error` when the source size is not
  # two positive integers or the grid would exceed `@max_tiles`. An
  # invalid tile size or scale factor falls back to its default.
  defp tile_layout(assigns) do
    with {:ok, source_width} <- positive_integer(assigns.source_width),
         {:ok, source_height} <- positive_integer(assigns.source_height) do
      tile_width = positive_integer_or(assigns.tile_width, @default_tile_size)
      tile_height = positive_integer_or(assigns.tile_height, tile_width)
      scale = positive_integer_or(assigns.scale_factor, 1)

      layout = %{
        source_width: source_width,
        source_height: source_height,
        tile_width: tile_width,
        tile_height: tile_height,
        scale: scale
      }

      check_tile_count(layout)
    end
  end

  defp check_tile_count(layout) do
    columns = ceil_div(layout.source_width, layout.tile_width * layout.scale)
    rows = ceil_div(layout.source_height, layout.tile_height * layout.scale)

    if columns * rows <= @max_tiles do
      {:ok, layout}
    else
      :error
    end
  end

  defp positive_integer(value) when is_integer(value) and value > 0, do: {:ok, value}
  defp positive_integer(_value), do: :error

  defp positive_integer_or(value, _default) when is_integer(value) and value > 0, do: value
  defp positive_integer_or(_value, default), do: default

  defp render_tile_grid(assigns, layout) do
    tiles =
      layout.source_width
      |> build_tile_grid(
        layout.source_height,
        layout.tile_width,
        layout.tile_height,
        layout.scale
      )
      |> Enum.map(fn tile ->
        Map.put(tile, :url, build_tile_url(tile, assigns))
      end)

    rendered_w = ceil_div(layout.source_width, layout.scale)
    rendered_h = ceil_div(layout.source_height, layout.scale)

    columns = length(Enum.uniq_by(tiles, & &1.x))

    grid_template_columns =
      "auto "
      |> String.duplicate(columns)
      |> String.trim()

    rules =
      "display:grid;grid-template-columns:#{grid_template_columns};" <>
        "width:#{rendered_w}px;height:#{rendered_h}px;line-height:0"

    style = Style.attributes(assigns.rest, rules, assigns.nonce, "iiif-tiles-")

    assigns =
      assign(assigns, tiles: tiles, __css: style.css, __nonce: style.nonce, __rest: style.rest)

    ~H"""
    <style :if={@__css} nonce={@__nonce}><%= @__css %></style>
    <div {@__rest}>
      <img :for={tile <- @tiles} src={tile.url} width={tile.rendered_w} height={tile.rendered_h} />
    </div>
    """
  end

  # Walks the source pixel space in row-major order, emitting a
  # tile descriptor per cell. The last tile in each axis is
  # clipped to the remaining source pixels (so an N×N source with
  # tile T may produce a final partial tile of T-mod-N pixels).
  defp build_tile_grid(src_w, src_h, tile_w, tile_h, scale) do
    region_w = tile_w * scale
    region_h = tile_h * scale

    for y <- 0..(src_h - 1)//region_h,
        x <- 0..(src_w - 1)//region_w do
      remaining_w = min(region_w, src_w - x)
      remaining_h = min(region_h, src_h - y)
      rendered_w = ceil_div(remaining_w, scale)
      rendered_h = ceil_div(remaining_h, scale)

      %{
        x: x,
        y: y,
        region_w: remaining_w,
        region_h: remaining_h,
        rendered_w: rendered_w,
        rendered_h: rendered_h
      }
    end
  end

  defp build_tile_url(tile, assigns) do
    quality = iiif_quality_token(assigns.iiif_quality)
    format = iiif_format_token(assigns.format || assigns.iiif_format)
    identifier_path = identifier_path(assigns)

    region = "#{tile.x},#{tile.y},#{tile.region_w},#{tile.region_h}"
    size = "#{tile.rendered_w},#{tile.rendered_h}"

    URL.sign(
      "#{identifier_path}/#{region}/#{size}/0/#{quality}.#{format}",
      :iiif,
      signing_options(assigns)
    )
  end

  defp signing_options(assigns) do
    [sign: assigns[:sign], sign_expires_at: assigns[:sign_expires_at]]
  end

  defp iiif_quality_token(:gray), do: "gray"
  defp iiif_quality_token(:bitonal), do: "bitonal"
  defp iiif_quality_token(:color), do: "color"
  defp iiif_quality_token(_), do: "default"

  defp iiif_format_token(:jpeg), do: "jpg"
  defp iiif_format_token(:png), do: "png"
  defp iiif_format_token(:webp), do: "webp"
  defp iiif_format_token(:gif), do: "gif"
  defp iiif_format_token(:tiff), do: "tif"
  defp iiif_format_token(:jp2), do: "jp2"
  defp iiif_format_token(_), do: "jpg"

  # `<host><prefix>/<identifier>`, taken from the info.json URL so
  # that `source_prefix` and identifier encoding are applied
  # exactly as the URL builder applies them.
  defp identifier_path(assigns) do
    info_url =
      URL.iiif_info_url(
        source_path: assigns.src,
        source_prefix: assigns.source_prefix,
        host: assigns.host,
        iiif_prefix: assigns.iiif_prefix
      )

    String.replace_suffix(info_url, "/info.json", "")
  end

  defp ceil_div(a, b), do: div(a + b - 1, b)

  # ── :viewer ─────────────────────────────────────────────────────
  #
  # Emits a sized container `<div>` carrying enough data attributes
  # for a deep-zoom JS viewer (OpenSeadragon, Mirador, Leaflet-IIIF)
  # to mount on. The static fallback `<img>` inside is what the user
  # sees before the JS runs (and what no-JS clients see permanently).
  #
  # We deliberately don't ship the JS — the user's app supplies it
  # via a Phoenix LiveView Hook or a plain mount script that listens
  # for elements matching `[data-iiif-viewer]`. The `data-iiif-info-url`
  # attribute is the only contract; viewers that speak IIIF Image API
  # 3.0 all read it the same way.

  defp render_viewer(assigns) do
    info_url =
      URL.iiif_info_url(
        source_path: assigns.src,
        source_prefix: assigns.source_prefix,
        host: assigns.host,
        iiif_prefix: assigns.iiif_prefix
      )

    width = positive_integer_or(assigns.width, @default_viewer_width)
    height = positive_integer_or(assigns.height, @default_viewer_height)
    fallback_size = positive_integer_or(assigns.fallback_size, width)

    fallback_pipeline = %Pipeline{
      ops: [%Ops.Resize{width: fallback_size, upscale?: false}],
      output: %Ops.Format{}
    }

    fallback_url =
      URL.iiif(
        fallback_pipeline,
        [
          source_path: assigns.src,
          source_prefix: assigns.source_prefix,
          host: assigns.host,
          iiif_prefix: assigns.iiif_prefix,
          iiif_format: assigns.iiif_format
        ] ++ signing_options(assigns)
      )

    style =
      Style.attributes(
        assigns.rest,
        "width:#{width}px;height:#{height}px",
        assigns.nonce,
        "iiif-viewer-",
        "width:100%;height:100%;object-fit:contain"
      )

    assigns =
      assign(assigns,
        __info_url: info_url,
        __fallback_url: fallback_url,
        __css: style.css,
        __nonce: style.nonce,
        __rest: style.rest,
        __fallback_attributes: fallback_attributes(style.child_style)
      )

    ~H"""
    <style :if={@__css} nonce={@__nonce}><%= @__css %></style>
    <div data-iiif-info-url={@__info_url} data-iiif-viewer={viewer_name(@viewer)} {@__rest}>
      <img src={@__fallback_url} {@__fallback_attributes} />
    </div>
    """
  end

  # LiveView renders `style={nil}` as `style=""`, so the fallback
  # `<img>` gets a `style` only when its rule is inline.
  defp fallback_attributes(nil), do: %{}
  defp fallback_attributes(style), do: %{style: style}

  defp viewer_name(viewer) when is_atom(viewer) and not is_nil(viewer), do: Atom.to_string(viewer)
  defp viewer_name(viewer) when is_binary(viewer) and viewer != "", do: viewer
  defp viewer_name(_viewer), do: nil
end
