defmodule Image.ComponentsTest do
  use ExUnit.Case, async: true
  import Phoenix.Component, only: [sigil_H: 2]
  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias Image.Components
  alias Image.Components.URL
  alias Image.Plug.Pipeline.Operations
  alias Image.Plug.Signing
  alias Phoenix.HTML.Safe

  doctest Components

  describe "build_pipeline/1" do
    test "empty assigns → empty Pipeline" do
      pipeline = Components.build_pipeline(%{})
      assert pipeline.operations == []
      assert pipeline.output == nil
    end

    test "resize fields populate Operations.Resize" do
      pipeline =
        Components.build_pipeline(%{
          width: 600,
          height: 400,
          fit: :cover,
          gravity: :face,
          dpr: 2,
          face_zoom: 0.6
        })

      assert [%Operations.Resize{} = resize] = pipeline.operations
      assert resize.width == 600
      assert resize.height == 400
      assert resize.fit == :cover
      assert resize.gravity == :face
      assert resize.dpr == 2
      assert resize.face_zoom == 0.6
    end

    test "format and quality populate Operations.Format" do
      pipeline = Components.build_pipeline(%{format: :webp, quality: 80})
      assert pipeline.output == %Operations.Format{type: :webp, quality: 80}
    end

    test "blur sigma > 0 prepends Operations.Blur" do
      pipeline = Components.build_pipeline(%{blur: 4.5})
      assert Enum.find(pipeline.operations, &match?(%Operations.Blur{sigma: 4.5}, &1))
    end

    test "blur sigma == 0 does not add an Operations.Blur" do
      pipeline = Components.build_pipeline(%{blur: 0})
      refute Enum.any?(pipeline.operations, &match?(%Operations.Blur{}, &1))
    end

    test "tint accepts hex string and normalises to [r, g, b]" do
      pipeline = Components.build_pipeline(%{tint: "#80a0c0"})
      assert [%Operations.Tint{color: [128, 160, 192]}] = pipeline.operations
    end

    test "tint accepts hex string without leading #" do
      pipeline = Components.build_pipeline(%{tint: "ff0000"})
      assert [%Operations.Tint{color: [255, 0, 0]}] = pipeline.operations
    end

    test "tint accepts already-RGB list" do
      pipeline = Components.build_pipeline(%{tint: [10, 20, 30]})
      assert [%Operations.Tint{color: [10, 20, 30]}] = pipeline.operations
    end

    test "tint with garbage value is silently dropped" do
      pipeline = Components.build_pipeline(%{tint: "not a colour"})
      assert pipeline.operations == []
    end

    test "vignette > 0 prepends Operations.Vignette" do
      pipeline = Components.build_pipeline(%{vignette: 0.6})
      assert Enum.find(pipeline.operations, &match?(%Operations.Vignette{strength: 0.6}, &1))
    end

    test "vignette == 0 does not add an Operations.Vignette" do
      pipeline = Components.build_pipeline(%{vignette: 0})
      refute Enum.any?(pipeline.operations, &match?(%Operations.Vignette{}, &1))
    end
  end

  describe "build_pipeline/1 drops values outside the IR's domain" do
    @providers [:cloudflare, :cloudinary, :imgix, :imagekit, :iiif]
    @junk [nil, "", :"", "600", %{}, [1], {:other}]

    @invalid %{
      width: [0, -5, 1.5] ++ @junk,
      height: [0, -5, 1.5] ++ @junk,
      dpr: [0, -1, 1.5] ++ @junk,
      quality: [0, 101, -1, 50.0] ++ @junk,
      face_zoom: [-0.1, 1.1, 5] ++ @junk,
      fit: [:bogus, "cover", 1] ++ @junk,
      gravity:
        [
          :bogus,
          "face",
          {:xy, "a", 0.5},
          {:xy, -0.1, 0.5},
          {:xy, 0.5, 1.5},
          {:pixel, -1, 0},
          {:pixel, 1.5, 2},
          {:pixel, "a", 2},
          {:focal, 1.5, 0},
          {:focal, "a", 0},
          {:crop_offset, -1, 0},
          {:crop_center, 1.5, 2}
        ] ++ @junk,
      format: [:bogus, "webp", 1] ++ @junk,
      blur: [0, -1] ++ @junk,
      sharpen: [0, -1] ++ @junk,
      vignette: [0, -0.5, 1.5] ++ @junk,
      brightness: [-0.1] ++ @junk,
      contrast: [-1] ++ @junk,
      saturation: [-2] ++ @junk,
      gamma: [0, -1] ++ @junk,
      iiif_quality: [:bogus, "gray"] ++ @junk,
      tint: [[256, 0, 0], [-1, 0, 0], [1.0, 0, 0], "#zzzzzz", "+1+2+3"] ++ @junk,
      rotate: [0, 360, "90", :ninety] ++ @junk,
      trim: [false, "true", 1] ++ @junk,
      background: ["red", "f00", "#ggg", "#12345", "rgb(1,2,3)", 0xFF0000] ++ @junk,
      region:
        [
          {:pixels, -1, 0, 10, 10},
          {:pixels, 0, 0, 0, 10},
          {:pixels, "a", 0, 10, 10},
          {:percent, 50, 0, 60, 10},
          {:percent, 0, 0, 0, 10},
          {:other, 0, 0, 1, 1}
        ] ++ @junk
    }

    test "every invalid value yields the URL built without it, for every provider" do
      base = %{width: 300, gravity: :face}

      for {key, values} <- @invalid, value <- values, provider <- @providers do
        expected = provider_url(provider, Map.delete(base, key))
        actual = provider_url(provider, Map.put(base, key, value))

        assert actual == expected,
               "#{key}=#{inspect(value)} on #{provider}: #{actual} != #{expected}"
      end
    end

    test "boundary values inside the domain pass through" do
      pipeline =
        Components.build_pipeline(%{
          width: 1,
          quality: 100,
          face_zoom: 1,
          gravity: {:xy, 0, 1},
          vignette: 1,
          brightness: 0,
          tint: [255, 0, 0],
          region: {:percent, 0, 0, 100, 100}
        })

      assert %Operations.Resize{width: 1, face_zoom: 1, gravity: {:xy, 0, 1}} =
               Enum.find(pipeline.operations, &match?(%Operations.Resize{}, &1))

      assert %Operations.Format{quality: 100} = pipeline.output
      assert Enum.any?(pipeline.operations, &match?(%Operations.Vignette{strength: 1.0}, &1))
      assert Enum.any?(pipeline.operations, &match?(%Operations.Adjust{brightness: 0}, &1))
      assert Enum.any?(pipeline.operations, &match?(%Operations.Tint{color: [255, 0, 0]}, &1))
    end

    test "rotate, trim and background reach the URL" do
      pipeline = Components.build_pipeline(%{rotate: 90, trim: true, background: "#F00"})

      assert URL.cloudflare(pipeline, source_path: "/x.jpg") ==
               "/cdn-cgi/image/rotate=90,trim=border,background=%23ff0000/x.jpg"

      # imgix turns counter-clockwise, so a clockwise quarter turn is 270.
      assert URL.imgix(pipeline, source_path: "/x.jpg") ==
               "/x.jpg?rot=270&trim=auto&bg=ff0000"
    end

    test "width and height are those of the rotated image" do
      pipeline = Components.build_pipeline(%{rotate: 90, width: 400, height: 300})

      assert URL.cloudflare(pipeline, source_path: "/x.jpg") =~ "width=400,height=300"
      assert URL.cloudinary(pipeline, source_path: "/x.jpg") =~ "w_400,h_300"

      # IIIF sizes before it rotates, so a quarter turn swaps them.
      assert URL.iiif(pipeline, source_path: "/x.jpg") =~ "/full/^!300,400/90/"
    end

    test "a relative focal point reaches the imgix URL" do
      pipeline =
        Components.build_pipeline(%{width: 300, height: 60, gravity: {:focal, 0.25, 0.75}})

      assert URL.imgix(pipeline, source_path: "/x.jpg") =~
               "crop=focalpoint&fp-x=0.25&fp-y=0.75"
    end

    test "the ImageKit fits and crop placements reach the ImageKit URL" do
      pipeline =
        Components.build_pipeline(%{
          width: 300,
          height: 60,
          fit: :extract,
          gravity: {:crop_center, 150, 250}
        })

      assert URL.imagekit(pipeline, source_path: "/x.jpg") =~ "cm-extract,xc-150,yc-250"

      outside = Components.build_pipeline(%{width: 300, height: 60, fit: :outside})
      assert URL.imagekit(outside, source_path: "/x.jpg") =~ "c-at_least"
    end

    test "a pixel focal point reaches the Cloudinary URL" do
      html =
        image_html(
          provider: :cloudinary,
          width: 300,
          height: 60,
          fit: :cover,
          gravity: {:pixel, 216, 432}
        )

      assert html =~ "g_xy_center,x_216,y_432"
    end

    test "<.image> renders rather than raising on invalid attributes" do
      html = image_html(width: "600", blur: "5", gravity: {:xy, "a", 2}, iiif_quality: "gray")
      assert html =~ ~s(src="/cdn-cgi/image/format=auto/cat.jpg")
    end
  end

  describe "image/1 and picture/1 render any attribute value" do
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

    @any_bases [
      %{width: 300},
      %{width: 300, height: 200, widths: [200, 400], blur: 2, aspect_ratio: 1.5},
      %{height: 300, aspect_ratio: 2, widths: [200], fit: :scale_up},
      %{width: 300, widths: [200], fit: :extract, gravity: {:crop_offset, 5, 5}, rotate: 90}
    ]

    test "on every provider" do
      components = [image: &Components.image/1, picture: &Components.picture/1]

      for {name, component} <- components,
          attribute <- attribute_names(name),
          provider <- @providers,
          base <- @any_bases,
          value <- @any_values do
        assigns =
          base
          |> Map.merge(%{src: "/cat.jpg", provider: provider})
          |> Map.put(attribute, value)

        html = render_component(component, assigns)
        assert String.valid?(html), "#{name} #{attribute}=#{inspect(value)} on #{provider}"
      end
    end

    test "with src as given when there is no such provider" do
      for provider <- [nil, :nope, "cloudflare", %{}] do
        assigns = [src: "/a b.jpg?v=1", provider: provider, width: 300, widths: [200, 400]]

        html = render_component(&Components.image/1, assigns)
        assert String.trim(html) == ~s(<img src="/a b.jpg?v=1" width="300">)

        html = render_component(&Components.picture/1, assigns)
        assert html =~ ~s(<img src="/a b.jpg?v=1" width="300">)
        refute html =~ "<source"
      end
    end

    defp attribute_names(component) do
      for %{name: name} <- Components.__components__()[component].attrs, name != :rest do
        name
      end
    end
  end

  describe "image/1 render" do
    test "renders an <img> with the projected URL" do
      assigns = %{}

      html =
        ~H"""
        <Image.Components.image src="/cat.jpg" provider={:cloudflare} width={200} />
        """
        |> rendered_to_string()

      assert html =~ ~s(<img )
      assert html =~ ~s(src="/cdn-cgi/image/width=200,fit=contain/cat.jpg")
    end

    test "honors :host" do
      html =
        render_component(&Components.image/1,
          src: "/cat.jpg",
          provider: :imgix,
          host: "https://my.imgix.net",
          width: 100
        )

      assert html =~ ~s(src="https://my.imgix.net/cat.jpg?w=100")
    end

    test "passes through HTML attributes via :rest" do
      html =
        render_component(&Components.image/1,
          src: "/cat.jpg",
          provider: :cloudflare,
          alt: "a cat",
          class: "thumb"
        )

      assert html =~ ~s(alt="a cat")
      assert html =~ ~s(class="thumb")
    end
  end

  describe "image/1 intrinsic size" do
    test "emits width and height from the transform dimensions" do
      html = image_html(width: 800, height: 400, fit: :cover)

      assert html =~ ~s(width="800")
      assert html =~ ~s(height="400")
    end

    test "derives height from a {width, height} aspect ratio" do
      html = image_html(width: 600, aspect_ratio: {3000, 2000})

      assert html =~ ~s(width="600")
      assert html =~ ~s(height="400")
    end

    test "derives width from a numeric aspect ratio" do
      html = image_html(height: 300, aspect_ratio: 1.5)

      assert html =~ ~s(width="450")
      assert html =~ ~s(height="300")
    end

    test "emits only width when nothing gives the height" do
      html = image_html(width: 600)

      assert html =~ ~s(width="600")
      refute html =~ ~s( height=")
    end

    test "emits neither when no dimension is given" do
      html = image_html([])

      refute html =~ ~s( width=")
      refute html =~ ~s( height=")
    end

    test "ignores invalid dimensions and aspect ratios" do
      for aspect_ratio <- [nil, "", :"", "3:2", 0, -1.5, {0, 2}, {3, -2}, {1.5, 2}, %{}, [3, 2]] do
        html = image_html(width: 600, aspect_ratio: aspect_ratio)

        assert html =~ ~s(width="600")
        refute html =~ ~s( height=")
      end

      html = image_html(width: 0, height: -5, aspect_ratio: 1.5)
      refute html =~ ~s( width=")
      refute html =~ ~s( height=")
    end
  end

  describe "image/1 srcset" do
    test "generates width-descriptor rows from :widths" do
      html = image_html(width: 800, widths: [1600, 400, 800])

      assert html =~
               ~s(srcset="/cdn-cgi/image/width=400,fit=contain/cat.jpg 400w, /cdn-cgi/image/width=800,fit=contain/cat.jpg 800w, /cdn-cgi/image/width=1600,fit=contain/cat.jpg 1600w")

      assert html =~ ~s(src="/cdn-cgi/image/width=800,fit=contain/cat.jpg")
    end

    test "rows keep the width:height ratio and drop dpr" do
      html = image_html(width: 800, height: 400, fit: :cover, dpr: 2, widths: [400])

      assert html =~ ~s(srcset="/cdn-cgi/image/width=400,height=200,fit=cover/cat.jpg 400w")
    end

    test "rows of a fit that does not scale are the src image scaled" do
      attributes = [width: 800, height: 400, dpr: 2, widths: [400]]

      for {provider, fit, row} <- [
            {:cloudinary, :extract, "/demo/image/upload/w_800,h_400,c_crop/w_400/cat.jpg"},
            {:cloudinary, :pad_unscaled,
             "/demo/image/upload/w_800,h_400,c_mpad,b_white/w_400/cat.jpg"},
            {:cloudinary, :pad_extract,
             "/demo/image/upload/w_800,h_400,c_crop/w_800,h_400,c_mpad,b_white/w_400/cat.jpg"},
            {:imagekit, :extract, "/demo/tr:w-800,h-400,cm-extract:w-400/cat.jpg"},
            {:imagekit, :pad_unscaled, "/demo/tr:w-800,h-400,cm-pad_extract:w-400/cat.jpg"},
            {:imagekit, :pad_extract, "/demo/tr:w-800,h-400,cm-pad_extract:w-400/cat.jpg"}
          ] do
        assert image_html([provider: provider, fit: fit] ++ attributes) =~
                 ~s(srcset="#{row} 400w")
      end
    end

    test "rows scale blur and sharpen from width" do
      attributes = [widths: [400, 800, 1600], blur: 4, sharpen: 2.0]

      assert blurs_and_sharpens([width: 800] ++ attributes) ==
               [{"3", "1"}, {"7", "2"}, {"15", "4"}]

      assert blurs_and_sharpens([width: 800, fit: :scale_up] ++ attributes) ==
               [{"3", "1"}, {"7", "2"}, {"15", "4"}]

      assert blurs_and_sharpens(attributes) == [{"7", "2"}, {"7", "2"}, {"7", "2"}]
    end

    test "rows of a fit that does not scale keep the blur of src" do
      html =
        image_html(provider: :imagekit, fit: :extract, width: 800, widths: [400], blur: 4.0)

      assert html =~ ~s(srcset="/demo/tr:w-800,cm-extract,bl-4:w-400/cat.jpg 400w")
    end

    test "rows do not raise on a huge or invalid blur" do
      assert image_html(width: 100, widths: [1600], blur: 1.0e308) =~
               "width=1600,fit=contain,blur=250/cat.jpg 1600w"

      refute image_html(width: 100, widths: [1600], blur: "4") =~ "blur"
    end

    test "rows of :scale_up are resized where it would never shrink them" do
      attributes = [fit: :scale_up, width: 800, height: 400, widths: [400]]

      assert image_html(attributes) =~
               ~s(srcset="/cdn-cgi/image/width=400,fit=contain/cat.jpg 400w")

      assert image_html([provider: :cloudinary] ++ attributes) =~
               ~s(srcset="/demo/image/upload/w_400/cat.jpg 400w")
    end

    test "rows scale a gravity in the pixels of the resized image, and no other" do
      attributes = [width: 800, height: 400, fit: :cover, widths: [300]]

      for {provider, gravity, row} <- [
            {:imagekit, {:crop_offset, 101, 50}, "/demo/tr:w-300,h-150,x-37,y-18/cat.jpg"},
            {:imagekit, {:crop_center, 400, 200}, "/demo/tr:w-300,h-150,xc-150,yc-75/cat.jpg"},
            {:cloudinary, {:pixel, 100, 50},
             "/demo/image/upload/w_300,h_150,c_fill,g_xy_center,x_100,y_50/cat.jpg"}
          ] do
        assert image_html([provider: provider, gravity: gravity] ++ attributes) =~
                 ~s(srcset="#{row} 300w")
      end
    end

    test "defaults sizes to the layout width" do
      html = image_html(width: 800, widths: [400, 800])
      assert html =~ ~s[sizes="(min-width: 800px) 800px, 100vw"]
    end

    test "defaults sizes to 100vw without a width" do
      html = image_html(widths: [400, 800])
      assert html =~ ~s(sizes="100vw")
    end

    test "an explicit sizes wins" do
      html = image_html(width: 800, widths: [400], sizes: "50vw")
      assert html =~ ~s(sizes="50vw")
    end

    test "an explicit srcset wins and gets no default sizes" do
      html = image_html(width: 800, widths: [400], srcset: "/a.jpg 1x, /b.jpg 2x")

      assert html =~ ~s(srcset="/a.jpg 1x, /b.jpg 2x")
      refute html =~ ~s(sizes=)
    end

    test "invalid widths are dropped and duplicates removed" do
      html = image_html(width: 800, widths: [400, 400, 0, -1, "800", nil, 1.5])
      assert html =~ ~s(srcset="/cdn-cgi/image/width=400,fit=contain/cat.jpg 400w")
    end

    test "no srcset or sizes without valid widths" do
      for widths <- [[], [0, "x"], nil] do
        html = image_html(width: 800, widths: widths)

        refute html =~ ~s(srcset=)
        refute html =~ ~s(sizes=)
      end
    end
  end

  describe "picture/1 formats" do
    test "are AVIF and WebP by default, and none on IIIF" do
      for provider <- [:cloudflare, :cloudinary, :imgix, :imagekit] do
        assert source_types(provider: provider) == ["image/avif", "image/webp"]
      end

      assert source_types(provider: :iiif) == []
      assert picture_html(provider: :iiif, width: 200) =~ ~r{<img src="[^"]+/default\.jpg"}
    end

    test "each have the type their URL asks for" do
      written = [
        cloudflare: [avif: "format=avif", webp: "format=webp", jpeg: "format=jpeg"],
        cloudinary: [avif: "f_avif", jxl: "f_jxl", webp: "f_webp", jpeg: "f_jpg", png: "f_png"],
        imgix: [avif: "fm=avif", jxl: "fm=jxl", webp: "fm=webp", jpeg: "fm=jpg", png: "fm=png"],
        imagekit: [avif: "f-avif", webp: "f-webp", jpeg: "f-jpg", png: "f-png"],
        iiif: [webp: "default.webp", jpeg: "default.jpg", png: "default.png", gif: "default.gif"]
      ]

      for {provider, formats} <- written, {format, token} <- formats do
        html = picture_html(provider: provider, formats: [format])

        assert [_, type, srcset] = Regex.run(~r/<source type="([^"]+)" srcset="([^"]+)"/, html)
        assert type == "image/#{format}"
        assert srcset =~ token
      end
    end

    test "the provider has no URL for get no row" do
      assert source_types(provider: :iiif, formats: [:avif, :webp]) == ["image/webp"]

      assert source_types(provider: :cloudinary, formats: [:baseline_jpeg, :gif, :png]) == [
               "image/jpeg",
               "image/png"
             ]

      assert source_types(provider: :imgix, formats: [:baseline_jpeg]) == ["image/jpeg"]

      # Only Cloudinary and imgix write a JPEG XL.
      for provider <- [:cloudflare, :imagekit, :iiif] do
        assert source_types(provider: provider, formats: [:jxl]) == []
      end

      assert source_types(provider: :cloudinary, formats: [:jxl, :avif, :webp]) ==
               ["image/jxl", "image/avif", "image/webp"]

      for provider <- @providers do
        assert source_types(provider: provider, formats: [:pdf, :json, :bogus, "avif", nil]) == []
      end
    end

    test "are the default when no list is given, and may be empty" do
      for formats <- [nil, :avif, "avif", %{}] do
        assert source_types(formats: formats) == ["image/avif", "image/webp"]
      end

      assert source_types(formats: []) == []
    end

    test "of :auto have no type, as the provider chooses" do
      html = picture_html(formats: [:auto])
      assert html =~ ~s(<source srcset="/cdn-cgi/image/format=auto/cat.jpg">)
    end
  end

  describe "picture/1 intrinsic size and srcset" do
    test "the fallback <img> carries width and height" do
      html = picture_html(width: 600, aspect_ratio: 1.5, formats: [:avif])

      assert html =~ ~r{<img[^>]* width="600"}
      assert html =~ ~r{<img[^>]* height="400"}
    end

    test "each <source> and the fallback get width-descriptor rows and sizes" do
      html = picture_html(width: 600, widths: [300, 600], formats: [:avif])

      assert html =~
               ~s(srcset="/cdn-cgi/image/width=300,fit=contain,format=avif/cat.jpg 300w, /cdn-cgi/image/width=600,fit=contain,format=avif/cat.jpg 600w")

      assert html =~
               ~s(srcset="/cdn-cgi/image/width=300,fit=contain/cat.jpg 300w, /cdn-cgi/image/width=600,fit=contain/cat.jpg 600w")

      assert html =~ ~r{<source[^>]* sizes="\(min-width: 600px\) 600px, 100vw"}
      assert html =~ ~r{<img[^>]* sizes="\(min-width: 600px\) 600px, 100vw"}
    end

    test "an explicit srcset and sizes reach the fallback <img>" do
      html =
        picture_html(width: 600, formats: [:avif], srcset: "/a.jpg 1x, /b.jpg 2x", sizes: "50vw")

      assert html =~ ~r{<img[^>]* srcset="/a.jpg 1x, /b.jpg 2x"}
      assert html =~ ~r{<img[^>]* sizes="50vw"}

      assert html =~
               ~s(<source type="image/avif" srcset="/cdn-cgi/image/width=600,fit=contain,format=avif/cat.jpg")
    end

    test "an explicit srcset replaces only the fallback's; <source> rows keep theirs" do
      html =
        picture_html(width: 600, widths: [300], formats: [:webp], srcset: "/a.jpg 1x")

      assert html =~ ~r{<img[^>]* srcset="/a.jpg 1x"}
      refute html =~ ~r{<img[^>]* sizes=}

      assert html =~
               ~r{<source type="image/webp" srcset="/cdn-cgi/image/width=300,fit=contain,format=webp/cat.jpg 300w" sizes="\(min-width: 600px\) 600px, 100vw"}
    end

    test "without widths, a <source> carries the single URL and no sizes" do
      html = picture_html(width: 600, formats: [:webp])

      assert html =~ ~s(srcset="/cdn-cgi/image/width=600,fit=contain,format=webp/cat.jpg")
      refute html =~ ~s(sizes=)
    end
  end

  describe "signing" do
    test "<.image> signs src and every srcset row as image_plug verifies them" do
      html =
        image_html(host: "/img", width: 800, widths: [400, 1600], sign: ["secret"])

      urls = emitted_urls(html)
      assert length(urls) == 3

      for url <- urls do
        assert Signing.verify(url, ["secret"], required?: true) == :ok
      end
    end

    test "<.image> carries sign_expires_at" do
      html = image_html(width: 200, sign: ["secret"], sign_expires_at: 1_900_000_000)
      assert html =~ ~r/src="[^"]*\?exp=1900000000&amp;sig=[0-9a-f]{64}"/
    end

    test "<.picture> signs every <source> row and the fallback" do
      html =
        picture_html(host: "/img", width: 600, widths: [300], formats: [:avif], sign: ["k"])

      urls = emitted_urls(html)
      assert length(urls) == 3

      for url <- urls do
        assert Signing.verify(url, ["k"], required?: true) == :ok
      end
    end

    test "an invalid sign value renders unsigned URLs rather than raising" do
      for sign <- [[], [""], [nil], [:k]] do
        html = image_html(width: 200, widths: [100], sign: sign)
        refute html =~ "sig="
      end
    end
  end

  describe "source_prefix" do
    test "<.image> strips it from src and every srcset row" do
      html =
        image_html(
          src: "/uploads/site-1/cat.jpg",
          source_prefix: "/uploads",
          host: "/img",
          width: 800,
          widths: [400]
        )

      assert html =~ ~s(src="/img/cdn-cgi/image/width=800,fit=contain/site-1/cat.jpg")
      assert html =~ ~s(srcset="/img/cdn-cgi/image/width=400,fit=contain/site-1/cat.jpg 400w")
      refute html =~ "uploads"
    end

    test "<.picture> strips it from every <source> and the fallback" do
      html =
        picture_html(src: "/uploads/cat.jpg", source_prefix: "/uploads", formats: [:webp])

      assert html =~ ~s(srcset="/cdn-cgi/image/format=webp/cat.jpg")
      assert html =~ ~s(src="/cdn-cgi/image/format=auto/cat.jpg")
      refute html =~ "uploads"
    end
  end

  describe "placeholder" do
    @placeholder "data:image/webp;base64,UklGRkAAAABXRUJQVlA4IDQAAADQAQCdASoQAAgAAUAmJaQAA3AA/vuUAAA="

    test "with a nonce, a <style nonce> element sets it on a class of the <img>" do
      html = image_html(width: 400, placeholder: @placeholder, nonce: "abc123", class: "rounded")

      assert [_, class] =
               Regex.run(~r/<img[^>]* class="(image-placeholder-[0-9a-f]{16}) rounded"/, html)

      assert html =~ ~s|<style nonce="abc123">.#{class}{background-image:url(#{@placeholder});|
      refute html =~ ~r/<img[^>]* style=/
    end

    test "without a nonce, it goes in the <img>'s style attribute, before the caller's" do
      html = image_html(width: 400, placeholder: @placeholder, style: "border:0")

      refute html =~ "<style"
      assert html =~ ~s|style="background-image:url(#{@placeholder});background-size:cover;|
      assert html =~ ~r/<img[^>]* style="[^"]*;border:0"/
    end

    test "an empty nonce is treated as no nonce" do
      html = image_html(placeholder: @placeholder, nonce: "")

      refute html =~ "<style"
      assert html =~ ~s|style="background-image:url(|
    end

    test "invalid placeholders are ignored" do
      oversized = "data:image/webp;base64," <> String.duplicate("A", 16_384)

      for placeholder <- [
            nil,
            "",
            :"",
            42,
            "/placeholder.webp",
            "https://example.com/p.webp",
            "data:text/html;base64,PHNjcmlwdD4=",
            "data:image/webp;base64,AA);}</style><script>alert(1)</script>",
            "data:image/svg+xml;utf8,<svg/>",
            oversized
          ] do
        html = image_html(width: 400, placeholder: placeholder, nonce: "n", class: "c")

        refute html =~ "<style"
        refute html =~ "background"
        assert html =~ ~s(class="c")
      end
    end

    test "class and style pass through unchanged without a placeholder" do
      html = image_html(class: "c", style: "border:0")

      assert html =~ ~s(class="c")
      assert html =~ ~s(style="border:0")
    end

    test "<.picture> puts the <style> before <picture> and the class on the fallback <img>" do
      html = picture_html(placeholder: @placeholder, nonce: "n", formats: [:webp])

      assert html =~ ~r/<style nonce="n">[^<]*<\/style>\s*<picture>/
      assert html =~ ~r/<img[^>]* class="image-placeholder-[0-9a-f]{16}"/
    end
  end

  describe "picture/1 render" do
    test "emits one <source> per format plus a fallback <img>" do
      html =
        render_component(&Components.picture/1,
          src: "/cat.jpg",
          provider: :cloudflare,
          formats: [:avif, :webp],
          width: 600
        )

      assert html =~ ~s(<picture>)
      assert html =~ ~s(<source type="image/avif")
      assert html =~ ~s(<source type="image/webp")
      assert html =~ ~s(<img )
    end

    test "<source> srcset URLs include their format" do
      html =
        render_component(&Components.picture/1,
          src: "/cat.jpg",
          provider: :cloudflare,
          formats: [:avif],
          width: 600
        )

      assert html =~ ~r{srcset="[^"]*format=avif[^"]*"}
    end
  end

  defp provider_url(provider, assigns) do
    pipeline = Components.build_pipeline(assigns)
    apply(Image.Components.URL, provider, [pipeline, [source_path: "/cat.jpg"]])
  end

  # The Cloudflare blur and sharpen of each `srcset` row.
  defp blurs_and_sharpens(attributes) do
    [_, srcset] = Regex.run(~r/srcset="([^"]+)"/, image_html(attributes))

    ~r/blur=([^,]+),sharpen=([^,\/]+)/
    |> Regex.scan(srcset, capture: :all_but_first)
    |> Enum.map(&List.to_tuple/1)
  end

  defp source_types(attributes) do
    ~r/<source type="([^"]+)"/
    |> Regex.scan(picture_html(attributes), capture: :all_but_first)
    |> Enum.concat()
  end

  defp image_html(attributes) do
    render_component(
      &Components.image/1,
      Keyword.merge([src: "/cat.jpg", provider: :cloudflare], attributes)
    )
  end

  defp picture_html(attributes) do
    render_component(
      &Components.picture/1,
      Keyword.merge([src: "/cat.jpg", provider: :cloudflare], attributes)
    )
  end

  # Every URL in `src` and `srcset` attributes, HTML-unescaped and
  # stripped of width descriptors.
  defp emitted_urls(html) do
    ~r/(?:src|srcset)="([^"]*)"/
    |> Regex.scan(html, capture: :all_but_first)
    |> Enum.flat_map(fn [value] -> String.split(value, ", ") end)
    |> Enum.map(fn entry ->
      entry
      |> String.split(" ")
      |> hd()
      |> String.replace("&amp;", "&")
    end)
    |> Enum.uniq()
  end

  defp rendered_to_string(rendered) do
    rendered
    |> Safe.to_iodata()
    |> IO.iodata_to_binary()
  end
end
