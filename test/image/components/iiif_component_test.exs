defmodule Image.Components.IIIFComponentTest do
  @moduledoc """
  Tests for `Image.Components.IIIF.iiif/1` — the IIIF-specific
  component with `:static`, `:tiles`, and `:viewer` modes.
  """

  use ExUnit.Case, async: true
  import Phoenix.LiveViewTest
  alias Image.Components.IIIF
  alias Image.Plug.Signing

  describe ":static mode (default)" do
    test "renders an <img> with the projected URL" do
      html =
        render_component(&IIIF.iiif/1,
          src: "/cat.jpg",
          host: "https://iiif.example.org",
          width: 400
        )

      assert html =~ ~s(<img )
      assert html =~ "https://iiif.example.org/iiif/3/cat.jpg/full/^400,/0/default.jpg"
    end

    test "honors iiif_quality={:gray}" do
      html =
        render_component(&IIIF.iiif/1, src: "/cat.jpg", iiif_quality: :gray, width: 200)

      assert html =~ "/0/gray.jpg"
    end

    test "honors region={{:pixels, x, y, w, h}}" do
      html =
        render_component(&IIIF.iiif/1,
          src: "/cat.jpg",
          region: {:pixels, 100, 50, 400, 300}
        )

      assert html =~ "/100,50,400,300/"
    end

    test "iiif_prefix overrides default" do
      html =
        render_component(&IIIF.iiif/1,
          src: "/cat.jpg",
          host: "https://iiif.wellcomecollection.org",
          iiif_prefix: "/image",
          width: 200
        )

      assert html =~ "https://iiif.wellcomecollection.org/image/cat.jpg/full/^200,/0/default.jpg"
    end

    test "passes through arbitrary HTML attributes" do
      html =
        render_component(&IIIF.iiif/1,
          src: "/cat.jpg",
          alt: "A cat",
          class: "thumb"
        )

      assert html =~ ~s(alt="A cat")
      assert html =~ ~s(class="thumb")
    end
  end

  describe ":tiles mode" do
    test "renders as :static when the source size is missing or invalid" do
      static = render_component(&IIIF.iiif/1, src: "/atlas.jpg", width: 400)

      for {source_width, source_height} <- [
            {nil, nil},
            {1024, nil},
            {nil, 1024},
            {0, 1024},
            {1024, -1},
            {"1024", 1024},
            {1024.0, 1024},
            {:"", 1024}
          ] do
        html =
          render_component(&IIIF.iiif/1,
            src: "/atlas.jpg",
            mode: :tiles,
            width: 400,
            source_width: source_width,
            source_height: source_height,
            tile_width: 256
          )

        assert html == static
      end
    end

    test "renders as :static when the grid would exceed 1024 tiles" do
      html =
        render_component(&IIIF.iiif/1,
          src: "/atlas.jpg",
          mode: :tiles,
          source_width: 1_000_000,
          source_height: 1_000_000,
          tile_width: 1
        )

      assert [_one] = Regex.scan(~r/<img /, html)
      refute html =~ "display:grid"
    end

    test "an invalid tile size or scale factor falls back to its default" do
      expected =
        render_component(&IIIF.iiif/1,
          src: "/atlas.jpg",
          mode: :tiles,
          source_width: 1024,
          source_height: 1024
        )

      for {tile_width, tile_height, scale_factor} <- [
            {0, nil, 1},
            {-512, nil, 1},
            {"512", nil, 1},
            {nil, nil, 1},
            {512, 0, 1},
            {512, "x", 1},
            {512, nil, 0},
            {512, nil, -2},
            {512, nil, 1.5}
          ] do
        html =
          render_component(&IIIF.iiif/1,
            src: "/atlas.jpg",
            mode: :tiles,
            source_width: 1024,
            source_height: 1024,
            tile_width: tile_width,
            tile_height: tile_height,
            scale_factor: scale_factor
          )

        assert html == expected
      end
    end

    test "renders a 2×2 grid for a 1024×1024 source with 512 tiles at scale 1" do
      html =
        render_component(&IIIF.iiif/1,
          src: "/atlas.jpg",
          host: "https://iiif.example.org",
          mode: :tiles,
          source_width: 1024,
          source_height: 1024,
          tile_width: 512,
          scale_factor: 1
        )

      # Four tiles at (0,0), (512,0), (0,512), (512,512), each
      # 512×512 source pixels rendered at 512×512.
      assert html =~ "/0,0,512,512/512,512/0/default.jpg"
      assert html =~ "/512,0,512,512/512,512/0/default.jpg"
      assert html =~ "/0,512,512,512/512,512/0/default.jpg"
      assert html =~ "/512,512,512,512/512,512/0/default.jpg"

      # Outer container declares the source dims as the rendered grid size.
      assert html =~ ~s(width:1024px;height:1024px)
      # 4 <img> elements (one per tile).
      assert length(Regex.scan(~r/<img /, html)) == 4
    end

    test "renders a 3×2 grid for a 1500×1024 source with 512 tiles at scale 1" do
      html =
        render_component(&IIIF.iiif/1,
          src: "/atlas.jpg",
          mode: :tiles,
          source_width: 1500,
          source_height: 1024,
          tile_width: 512
        )

      # 6 tiles total: 3 columns × 2 rows.
      assert length(Regex.scan(~r/<img /, html)) == 6
      # Last column on each row is clipped to 1500-1024=476 pixels wide.
      assert html =~ "/1024,0,476,512/476,512/0/default.jpg"
      assert html =~ "/1024,512,476,512/476,512/0/default.jpg"
    end

    test "scale_factor 2 halves rendered dimensions and doubles region size" do
      html =
        render_component(&IIIF.iiif/1,
          src: "/atlas.jpg",
          mode: :tiles,
          source_width: 1024,
          source_height: 1024,
          tile_width: 256,
          scale_factor: 2
        )

      # tile_width=256, scale=2 → each tile covers 512 source pixels
      # rendered at 256. So 2×2 grid covering 1024×1024, rendered at 512×512.
      assert html =~ "/0,0,512,512/256,256/0/default.jpg"
      assert html =~ "/512,512,512,512/256,256/0/default.jpg"
      assert html =~ ~s(width:512px;height:512px)
      assert length(Regex.scan(~r/<img /, html)) == 4
    end

    test "format= changes the tile extension" do
      html =
        render_component(&IIIF.iiif/1,
          src: "/x.jpg",
          mode: :tiles,
          source_width: 512,
          source_height: 512,
          tile_width: 512,
          format: :webp
        )

      assert html =~ "/0/default.webp"
      refute html =~ ".jpg\""
    end

    test "iiif_quality={:gray} appears in every tile URL" do
      html =
        render_component(&IIIF.iiif/1,
          src: "/x.jpg",
          mode: :tiles,
          source_width: 512,
          source_height: 512,
          tile_width: 512,
          iiif_quality: :gray
        )

      assert html =~ "/0/gray.jpg"
      refute html =~ "/0/default."
    end

    test "honors host + iiif_prefix" do
      html =
        render_component(&IIIF.iiif/1,
          src: "/x.jpg",
          host: "https://iiif.wellcomecollection.org",
          iiif_prefix: "/image",
          mode: :tiles,
          source_width: 512,
          source_height: 512
        )

      assert html =~
               "https://iiif.wellcomecollection.org/image/x.jpg/0,0,512,512/512,512/0/default.jpg"
    end
  end

  describe ":viewer mode" do
    test "renders a div with data-iiif-info-url and a fallback <img>" do
      html =
        render_component(&IIIF.iiif/1,
          src: "/portrait.jpg",
          host: "https://iiif.example.org",
          mode: :viewer
        )

      assert html =~ ~s(<div )

      assert html =~
               ~s(data-iiif-info-url="https://iiif.example.org/iiif/3/portrait.jpg/info.json")

      assert html =~ ~s(data-iiif-viewer="openseadragon")
      assert html =~ ~s(<img )
    end

    test "viewer override comes through as data-iiif-viewer" do
      html = render_component(&IIIF.iiif/1, src: "/x.jpg", mode: :viewer, viewer: :mirador)
      assert html =~ ~s(data-iiif-viewer="mirador")
    end

    test "default container size 800×600" do
      html = render_component(&IIIF.iiif/1, src: "/x.jpg", mode: :viewer)
      assert html =~ "width:800px;height:600px"
    end

    test "explicit width / height honored" do
      html =
        render_component(&IIIF.iiif/1,
          src: "/x.jpg",
          mode: :viewer,
          width: 1200,
          height: 900
        )

      assert html =~ "width:1200px;height:900px"
    end

    test "fallback <img> uses fallback_size for the IIIF size segment" do
      html =
        render_component(&IIIF.iiif/1,
          src: "/x.jpg",
          mode: :viewer,
          fallback_size: 400
        )

      assert html =~ "/full/!400,300/0/default.jpg"
    end

    test "phx-hook + id pass through for LiveView hooking" do
      html =
        render_component(&IIIF.iiif/1,
          src: "/x.jpg",
          mode: :viewer,
          id: "v1",
          "phx-hook": "OpenSeadragon"
        )

      assert html =~ ~s(id="v1")
      assert html =~ ~s(phx-hook="OpenSeadragon")
    end
  end

  describe "signing" do
    test ":static signs the <img> URL" do
      html = render_component(&IIIF.iiif/1, src: "/cat.jpg", width: 400, sign: ["k"])
      [url] = Regex.run(~r{src="([^"]*)"}, html, capture: :all_but_first)
      assert Signing.verify(url, ["k"], required?: true) == :ok
    end

    test ":tiles signs every tile URL" do
      html =
        render_component(&IIIF.iiif/1,
          src: "/cat.jpg",
          mode: :tiles,
          source_width: 1024,
          source_height: 600,
          tile_width: 512,
          sign: ["k"]
        )

      urls = Regex.scan(~r{src="([^"]*)"}, html, capture: :all_but_first)
      assert length(urls) == 4

      for [url] <- urls do
        assert Signing.verify(url, ["k"], required?: true) == :ok
      end
    end

    test ":viewer signs the fallback <img> but not the info.json URL" do
      html = render_component(&IIIF.iiif/1, src: "/cat.jpg", mode: :viewer, sign: ["k"])
      [url] = Regex.run(~r{<img[^>]* src="([^"]*)"}, html, capture: :all_but_first)

      assert Signing.verify(url, ["k"], required?: true) == :ok
      assert html =~ ~s(data-iiif-info-url="/iiif/3/cat.jpg/info.json")
    end
  end

  describe "source_prefix" do
    test "is stripped from the identifier in every mode" do
      common = [src: "/uploads/site-1/cat.jpg", source_prefix: "/uploads"]

      static = render_component(&IIIF.iiif/1, common ++ [width: 400])
      assert static =~ "/iiif/3/site-1%2Fcat.jpg/full/^400,/0/default.jpg"

      tiles =
        render_component(
          &IIIF.iiif/1,
          common ++ [mode: :tiles, source_width: 512, source_height: 512, tile_width: 512]
        )

      assert tiles =~ ~s(src="/iiif/3/site-1%2Fcat.jpg/0,0,512,512/512,512/0/default.jpg")

      viewer = render_component(&IIIF.iiif/1, common ++ [mode: :viewer])
      assert viewer =~ ~s(data-iiif-info-url="/iiif/3/site-1%2Fcat.jpg/info.json")
      refute static <> tiles <> viewer =~ "uploads"
    end
  end

  describe "invalid mode and viewer" do
    test "an unknown mode renders as :static" do
      static = render_component(&IIIF.iiif/1, src: "/cat.jpg", width: 400)

      for mode <- [:other, "tiles", nil, :""] do
        assert render_component(&IIIF.iiif/1, src: "/cat.jpg", width: 400, mode: mode) == static
      end
    end

    test "a viewer name that is not an atom or string is left out" do
      for viewer <- [nil, "", 42, %{}] do
        html = render_component(&IIIF.iiif/1, src: "/cat.jpg", mode: :viewer, viewer: viewer)

        assert html =~ "data-iiif-info-url"
        refute html =~ "data-iiif-viewer"
      end

      html = render_component(&IIIF.iiif/1, src: "/cat.jpg", mode: :viewer, viewer: "mirador")
      assert html =~ ~s(data-iiif-viewer="mirador")
    end
  end

  describe "Content-Security-Policy" do
    @tiles [
      src: "/atlas.jpg",
      mode: :tiles,
      source_width: 1024,
      source_height: 512,
      tile_width: 512
    ]

    test ":tiles with a nonce puts the grid rules in a <style nonce> and no inline style" do
      html = render_component(&IIIF.iiif/1, @tiles ++ [nonce: "n0", class: "atlas"])

      assert [_, class] = Regex.run(~r/<div class="(iiif-tiles-[0-9a-f]{16}) atlas"/, html)

      assert html =~
               ~s(<style nonce="n0">.#{class}{display:grid;grid-template-columns:auto auto;width:1024px;height:512px;line-height:0}</style>)

      refute html =~ "style=\""
    end

    test ":tiles without a nonce keeps the inline style, before the caller's" do
      html = render_component(&IIIF.iiif/1, @tiles ++ [style: "margin:0"])

      refute html =~ "<style"

      assert html =~
               ~s(style="display:grid;grid-template-columns:auto auto;width:1024px;height:512px;line-height:0;margin:0")
    end

    test ":viewer with a nonce styles the container and its fallback <img> by class" do
      html =
        render_component(&IIIF.iiif/1,
          src: "/cat.jpg",
          mode: :viewer,
          width: 640,
          height: 480,
          nonce: "n1"
        )

      assert [_, class] = Regex.run(~r/<div[^>]* class="(iiif-viewer-[0-9a-f]{16})"/, html)

      assert html =~
               ~s(<style nonce="n1">.#{class}{width:640px;height:480px}.#{class} img{width:100%;height:100%;object-fit:contain}</style>)

      refute html =~ "style=\""
    end

    test ":viewer without a nonce keeps both inline styles" do
      html = render_component(&IIIF.iiif/1, src: "/cat.jpg", mode: :viewer)

      refute html =~ "<style"
      assert html =~ ~s(style="width:800px;height:600px")
      assert html =~ ~s(style="width:100%;height:100%;object-fit:contain")
    end

    test "an empty nonce is treated as no nonce" do
      html = render_component(&IIIF.iiif/1, src: "/cat.jpg", mode: :viewer, nonce: "")

      refute html =~ "<style"
      assert html =~ ~s(style="width:800px;height:600px")
    end

    test "invalid viewer sizes fall back to the defaults" do
      for size <- [nil, 0, -1, "640", "1px;background:red", 1.5, :""] do
        html =
          render_component(&IIIF.iiif/1,
            src: "/cat.jpg",
            mode: :viewer,
            width: size,
            height: size,
            fallback_size: size
          )

        assert html =~ ~s(style="width:800px;height:600px")
        assert html =~ "/full/!800,600/0/default.jpg"
        refute html =~ "background"
      end
    end
  end

  describe "any attribute value" do
    @any_values [
      nil,
      true,
      :"",
      :nope,
      "",
      "x",
      <<255>>,
      <<1::3>>,
      0,
      -1,
      5,
      22.5,
      1.0e308,
      -1.0e308,
      1.0e-308,
      10 ** 400,
      -(10 ** 400),
      {},
      {10 ** 400, 1},
      {1, 10 ** 400},
      {:crop_offset, 10 ** 400, 1},
      {:focal, 10 ** 400, 0},
      {:pixels, 10 ** 400, 1, 1, 1},
      {:percent, 1.0e-308, 1, 1, 1},
      %{},
      [],
      [1 | 2],
      ["a" | :b],
      [:avif | :webp],
      [10 ** 400, 400],
      [%{}],
      %URI{host: "h", path: "x"}
    ]

    test "renders in every mode" do
      for mode <- [:static, :tiles, :viewer],
          nonce <- [nil, "n"],
          %{name: name} <- IIIF.__components__().iiif.attrs,
          name != :rest,
          value <- @any_values do
        assigns =
          Map.put(
            %{src: "/cat.jpg", mode: mode, nonce: nonce, source_width: 900, source_height: 600},
            name,
            value
          )

        html = render_component(&IIIF.iiif/1, assigns)
        assert String.valid?(html), "#{name}=#{inspect(value)} in #{mode}"
      end
    end
  end

  describe ":static with invalid attributes" do
    test "renders the URL built without them rather than raising" do
      expected = render_component(&IIIF.iiif/1, src: "/cat.jpg", width: 400)

      for {key, value} <- [
            iiif_quality: :bogus,
            iiif_quality: "gray",
            height: -5,
            height: "300",
            fit: :bogus,
            region: {:pixels, -1, 0, 10, 10},
            format: "webp"
          ] do
        html = render_component(&IIIF.iiif/1, [{key, value}, src: "/cat.jpg", width: 400])
        assert html == expected, "#{key}=#{inspect(value)}"
      end
    end
  end
end
