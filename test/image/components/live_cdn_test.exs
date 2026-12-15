defmodule Image.Components.LiveCdnTest do
  @moduledoc """
  Live integration tests against the public demo endpoints of three
  of the four supported CDNs:

    * Cloudinary `res.cloudinary.com/demo/...`
    * imgix `assets.imgix.net/...`
    * ImageKit `ik.imagekit.io/demo/...`
    * Cloudflare `developers.cloudflare.com/cdn-cgi/image/...`, its
      documentation site, which serves its own images resized

  Each test builds a URL via `Image.Components.URL.<provider>/2`
  pointed at the demo host, fetches it, and asserts:

    * HTTP 200 (the demo service accepted our URL)
    * Content-Type is an image MIME (the demo service rendered
      a transformed image, not an HTML error page)
    * The response body decodes via `Image.from_binary/1`
    * The decoded dimensions roughly match what we asked for

  This is the highest-confidence test we can run for those CDNs
  without a paid account — it's the real edge service rendering
  our URLs.

  Tagged `:live_cdn`; **excluded by default** because each test
  hits the public Internet. Run with:

      mix test --include live_cdn

  Slow — typically 1–3 s per test, network-dependent.
  """

  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias Image.Components.URL
  alias Image.Plug.Pipeline
  alias Image.Plug.Pipeline.Operations
  alias Vix.Vips.Operation

  @moduletag :live_cdn
  @moduletag timeout: 30_000

  describe "Cloudinary demo (res.cloudinary.com/demo)" do
    @host "https://res.cloudinary.com"
    @source "/sample.jpg"

    test "width=400 cover" do
      pipeline = %Pipeline{
        operations: [%Operations.Resize{width: 400, height: 400, fit: :cover}],
        output: %Operations.Format{type: :jpeg, quality: 75}
      }

      url =
        URL.cloudinary(pipeline, source_path: @source, host: @host, cloudinary_account: "demo")

      {:ok, image, content_type} = fetch_image(url)

      assert content_type =~ ~r{^image/}
      assert_dimensions(image, expected_width: 400, expected_height: 400)
    end

    test "a vignette of 0 cuts the corners to white and keeps the centre" do
      [plain, cut] =
        for ops <- [[], [%Operations.Vignette{strength: 0.0}]] do
          pipeline = %Pipeline{
            operations: [%Operations.Resize{width: 300} | ops],
            output: %Operations.Format{type: :jpeg, quality: 100}
          }

          {:ok, image, _content_type} = fetch_image(demo_url(:cloudinary, pipeline))
          image
        end

      assert Image.get_pixel!(cut, 1, 1) == [255, 255, 255]
      refute Image.get_pixel!(plain, 1, 1) == [255, 255, 255]
      assert Image.get_pixel!(cut, 150, 95) == Image.get_pixel!(plain, 150, 95)
    end

    test "vignette renders" do
      pipeline = %Pipeline{
        operations: [
          %Operations.Resize{width: 600},
          %Operations.Vignette{strength: 0.6}
        ],
        output: %Operations.Format{type: :jpeg, quality: 75}
      }

      url =
        URL.cloudinary(pipeline, source_path: @source, host: @host, cloudinary_account: "demo")

      {:ok, image, content_type} = fetch_image(url)

      assert content_type =~ ~r{^image/}
      assert_dimensions(image, expected_width: 600)
    end

    test "blur sigma=4 → e_blur:400" do
      pipeline = %Pipeline{
        operations: [
          %Operations.Resize{width: 400},
          %Operations.Blur{sigma: 4.0}
        ],
        output: %Operations.Format{type: :jpeg, quality: 75}
      }

      url =
        URL.cloudinary(pipeline, source_path: @source, host: @host, cloudinary_account: "demo")

      {:ok, image, content_type} = fetch_image(url)

      assert content_type =~ ~r{^image/}
      assert_dimensions(image, expected_width: 400)
    end
  end

  describe "imgix demo (assets.imgix.net)" do
    @host "https://assets.imgix.net"
    @source "/frog.jpg"

    test "width=400 + format=auto" do
      pipeline = %Pipeline{
        operations: [%Operations.Resize{width: 400, height: 400, fit: :cover}],
        output: %Operations.Format{type: :auto, quality: 80}
      }

      url = URL.imgix(pipeline, source_path: @source, host: @host)
      {:ok, image, content_type} = fetch_image(url)

      assert content_type =~ ~r{^image/}
      assert_dimensions(image, expected_width: 400, expected_height: 400)
    end

    # The 800x600 frog fits a 400x400 box as 400x300 from row 50, and
    # imgix fills the rows above and below with copies of its edge rows.
    test ":pad_extend repeats the edge pixels into the box" do
      pipeline =
        Image.Components.build_pipeline(%{
          width: 400,
          height: 400,
          fit: :pad_extend,
          format: :png
        })

      url = URL.imgix(pipeline, source_path: @source, host: @host)
      {:ok, image, _content_type} = fetch_image(url)

      assert_dimensions(image, expected_width: 400, expected_height: 400)

      for x <- [20, 200, 380] do
        assert Image.get_pixel(image, x, 0) == Image.get_pixel(image, x, 50)
        assert Image.get_pixel(image, x, 399) == Image.get_pixel(image, x, 349)
      end
    end

    test "monochrome tint" do
      pipeline = %Pipeline{
        operations: [
          %Operations.Resize{width: 400},
          %Operations.Tint{color: [128, 80, 200]}
        ],
        output: %Operations.Format{type: :jpeg, quality: 75}
      }

      url = URL.imgix(pipeline, source_path: @source, host: @host)
      {:ok, image, content_type} = fetch_image(url)

      assert content_type =~ ~r{^image/}
      assert_dimensions(image, expected_width: 400)
    end

    test "centred percentage adjust effects" do
      pipeline = %Pipeline{
        operations: [
          %Operations.Resize{width: 400},
          %Operations.Adjust{brightness: 1.2, contrast: 1.3, saturation: 1.0, gamma: 1.0}
        ],
        output: %Operations.Format{type: :jpeg, quality: 75}
      }

      url = URL.imgix(pipeline, source_path: @source, host: @host)
      {:ok, image, content_type} = fetch_image(url)

      assert content_type =~ ~r{^image/}
      assert_dimensions(image, expected_width: 400)
    end
  end

  describe "ImageKit demo (ik.imagekit.io/demo)" do
    @host "https://ik.imagekit.io"
    @source "/medium_cafe_B1iTdD0C.jpg"

    test "width=400 + extract crop" do
      pipeline = %Pipeline{
        operations: [%Operations.Resize{width: 400, height: 400, fit: :cover}],
        output: %Operations.Format{type: :jpeg, quality: 75}
      }

      url =
        URL.imagekit(pipeline,
          source_path: @source,
          host: @host,
          imagekit_endpoint: "demo"
        )

      {:ok, image, content_type} = fetch_image(url)

      assert content_type =~ ~r{^image/}
      assert_dimensions(image, expected_width: 400, expected_height: 400)
    end

    test "format=webp + quality=70" do
      pipeline = %Pipeline{
        operations: [%Operations.Resize{width: 600}],
        output: %Operations.Format{type: :webp, quality: 70}
      }

      url =
        URL.imagekit(pipeline,
          source_path: @source,
          host: @host,
          imagekit_endpoint: "demo"
        )

      {:ok, image, content_type} = fetch_image(url)

      assert content_type =~ ~r{webp}
      assert_dimensions(image, expected_width: 600)
    end
  end

  # A wide crop forces the gravity to matter. A URL the CDN cannot
  # honour comes back as an error or as the untransformed original,
  # so the size check catches both.
  describe "gravity" do
    for provider <- [:cloudinary, :imgix, :imagekit],
        gravity <- [
          :north_east,
          :south_west,
          {:xy, 0.25, 0.75},
          {:focal, 0.25, 0.75},
          {:pixel, 216, 432}
        ] do
      test "#{provider} renders a 300x60 crop with gravity #{inspect(gravity)}" do
        gravity = unquote(Macro.escape(gravity))

        pipeline = %Pipeline{
          operations: [%Operations.Resize{width: 300, height: 60, fit: :cover, gravity: gravity}],
          output: %Operations.Format{type: :jpeg, quality: 75}
        }

        {:ok, image, content_type} = fetch_image(demo_url(unquote(provider), pipeline))

        assert content_type =~ ~r{^image/}
        assert_dimensions(image, expected_width: 300, expected_height: 60)
      end
    end
  end

  describe "Cloudinary gravity" do
    for gravity <- [:auto, :face, {:pixel, 216, 432}, :north],
        fit <-
          [:contain, :cover, :crop, :pad, :scale_down, :squeeze, :outside, :extract] ++
            [:aspect_crop, :scale_up, :pad_scale_down, :pad_unscaled, :pad_extract, :pad_extend] do
      test "#{inspect(gravity)} is accepted with the fit #{inspect(fit)}" do
        for size <- [%{width: 300, height: 200}, %{width: 300}, %{height: 200}, %{}] do
          resize = %Operations.Resize{
            fit: unquote(fit),
            gravity: unquote(Macro.escape(gravity)),
            face_zoom: 0.7
          }

          pipeline = %Pipeline{operations: [struct!(resize, size)], output: nil}
          assert {:ok, _image, "image/" <> _} = fetch_image(demo_url(:cloudinary, pipeline))
        end
      end
    end
  end

  describe "a srcset row" do
    @sources [
      cloudflare: {"https://developers.cloudflare.com", "/core-services-preview.png"},
      cloudinary: {"https://res.cloudinary.com", "/couple.jpg"},
      imgix: {"https://assets.imgix.net", "/frog.jpg"},
      imagekit: {"https://ik.imagekit.io", "/medium_cafe_B1iTdD0C.jpg"}
    ]

    for {provider, fit, gravity} <- [
          {:cloudflare, :scale_up, nil},
          {:cloudinary, :scale_up, nil},
          {:cloudinary, :extract, {:crop_offset, 10, 60}},
          {:cloudinary, :pad_unscaled, nil},
          {:cloudinary, :pad_extract, nil},
          {:imagekit, :extract, {:crop_offset, 10, 60}},
          {:imagekit, :pad_unscaled, nil},
          {:imagekit, :pad_extract, nil},
          {:imagekit, :cover, {:crop_offset, 0, 60}},
          {:imagekit, :cover, {:crop_center, 150, 200}}
        ] do
      test "shows what src shows, at its width: #{provider} #{fit} #{inspect(gravity)}" do
        {src, row} =
          src_and_row(unquote(provider),
            fit: unquote(fit),
            gravity: unquote(Macro.escape(gravity))
          )

        assert Image.width(row) == 150
        assert difference(row, resized_to(src, row)) < 8
      end
    end

    for provider <- [:cloudflare, :cloudinary, :imgix, :imagekit] do
      test "is as blurred as src: #{provider}" do
        {src, row} = src_and_row(unquote(provider), fit: :cover, blur: 8.0)
        {_src, unscaled} = src_and_row(unquote(provider), fit: :cover, blur: 16.0)

        scaled = resized_to(src, row)
        assert difference(row, scaled) < difference(unscaled, scaled) / 2
      end
    end

    defp src_and_row(provider, attributes) do
      {host, source} = @sources[provider]

      html =
        render_component(
          &Image.Components.image/1,
          [src: source, host: host, provider: provider] ++
            [width: 300, height: 160, widths: [150], format: :jpeg, quality: 95] ++ attributes
        )

      [_, src] = Regex.run(~r/ src="([^"]+)"/, html)
      [_, row] = Regex.run(~r/srcset="([^"]+) 150w"/, html)
      {:ok, src_image, _type} = fetch_image(String.replace(src, "&amp;", "&"))
      {:ok, row_image, _type} = fetch_image(String.replace(row, "&amp;", "&"))
      {src_image, row_image}
    end

    defp resized_to(image, other) do
      {:ok, resized} =
        Operation.thumbnail_image(image, Image.width(other),
          height: Image.height(other),
          size: :VIPS_SIZE_FORCE
        )

      resized
    end
  end

  describe "a JPEG XL" do
    for provider <- [:cloudinary, :imgix] do
      test "is what #{provider} answers with, whatever the Accept header" do
        pipeline = Image.Components.build_pipeline(%{width: 300, format: :jxl})

        {:ok, %{status: 200, body: body} = response} =
          Req.get(demo_url(unquote(provider), pipeline),
            headers: [accept: "image/*"],
            retry: false,
            decode_body: false
          )

        assert Req.Response.get_header(response, "content-type") == ["image/jxl"]
        assert jxl?(body)
      end
    end
  end

  describe "a <source> of a <picture>" do
    @formats [:jxl, :avif, :webp, :jpeg, :baseline_jpeg, :png]

    # Cloudflare has no PNG or JPEG XL, and ImageKit no JPEG XL, so they get
    # no row for them.
    @rows %{cloudflare: 4, cloudinary: 6, imgix: 6, imagekit: 5}

    for provider <- [:cloudflare, :cloudinary, :imgix, :imagekit] do
      test "answers with its type: #{provider}" do
        {host, source} = @sources[unquote(provider)]

        html =
          render_component(&Image.Components.picture/1,
            src: source,
            host: host,
            provider: unquote(provider),
            width: 200,
            formats: @formats
          )

        rows = Regex.scan(~r/<source type="([^"]+)" srcset="([^"]+)"/, html)
        assert length(rows) == @rows[unquote(provider)]

        # A browser that takes a row accepts its type and says so, without
        # which Cloudflare answers even a `format=avif` with a PNG.
        for [_, type, srcset] <- rows do
          assert accepted_type(String.replace(srcset, "&amp;", "&"), type <> ",image/*") == type
        end
      end
    end
  end

  # A 45 degree turn is outside image_plug's parsers but inside every
  # live CDN's grammar. CDNs differ in how they frame a rotated image
  # (imgix zooms to fill the same box), so the check is that it differs
  # from the unrotated one.
  describe "rotate and background" do
    # The box around a 3:2 image turned by 22.5 degrees is 1.18 times as wide
    # as it is high, and 1.14 times when turned by 27, as `a_22.5` is.
    test "Cloudinary turns by the nearest whole degree" do
      pipeline = Image.Components.build_pipeline(%{rotate: 22.5})
      assert {:ok, image, _} = fetch_image(demo_url(:cloudinary, pipeline))
      assert_in_delta Image.width(image) / Image.height(image), 1.18, 0.015
    end

    for provider <- [:cloudinary, :imgix, :imagekit] do
      test "#{provider} renders a 45 degree rotation" do
        plain = Image.Components.build_pipeline(%{width: 200, format: :png})
        rotated = Image.Components.build_pipeline(%{width: 200, rotate: 45, format: :png})

        {:ok, plain_image, _} = fetch_image(demo_url(unquote(provider), plain))
        {:ok, rotated_image, content_type} = fetch_image(demo_url(unquote(provider), rotated))

        assert content_type =~ ~r{^image/}
        assert Image.get_pixel(plain_image, 0, 0) != Image.get_pixel(rotated_image, 0, 0)
      end
    end

    for provider <- [:cloudinary, :imgix, :imagekit] do
      test "#{provider} pads with a background colour" do
        pipeline =
          Image.Components.build_pipeline(%{
            width: 300,
            height: 60,
            fit: :pad,
            background: "#ff0000",
            format: :png
          })

        {:ok, image, _content_type} = fetch_image(demo_url(unquote(provider), pipeline))

        assert_dimensions(image, expected_width: 300, expected_height: 60)
        assert {:ok, [red, green, blue | _]} = Image.get_pixel(image, 0, 0)
        assert red > 200 and green < 60 and blue < 60
      end
    end
  end

  describe "a query on the source" do
    @resize %Pipeline{operations: [%Operations.Resize{width: 100}], output: nil}

    for provider <- [:cloudflare, :cloudinary, :imgix, :imagekit] do
      test "#{provider} resizes a source with a query" do
        [url, query] =
          unquote(provider)
          |> demo_url(@resize, "?vsn=d")
          |> String.split("?")

        assert query =~ "vsn=d"
        {:ok, image, _content_type} = fetch_image("#{url}?#{query}")
        assert Image.width(image) == 100
      end
    end
  end

  describe "format" do
    for provider <- [:cloudflare, :cloudinary, :imgix, :imagekit] do
      test "#{provider} negotiates an :auto format from the Accept header" do
        pipeline = Image.Components.build_pipeline(%{width: 300, format: :auto})
        url = demo_url(unquote(provider), pipeline)

        assert accepted_type(url, "image/avif,image/webp,image/*") =~ ~r{image/(avif|webp)}
        assert accepted_type(url, "image/jpeg,image/png") =~ ~r{image/(jpeg|png)}
      end
    end

    defp accepted_type(url, accept) do
      {:ok, %{status: 200, headers: headers}} =
        Req.get(url, headers: [accept: accept], retry: false)

      content_type(headers)
    end
  end

  # Each CDN's blur is nearer a Gaussian blur of the same image by the
  # requested sigma than one by half or twice that, and its sharpen changes
  # the image as much as `Image.sharpen/2` by a sigma nearer the requested
  # one than those.
  describe "effect strength" do
    for provider <- [:cloudflare, :cloudinary, :imgix, :imagekit], sigma <- [2.0, 5.0] do
      test "#{provider} blurs by a sigma of #{sigma}" do
        plain = with_effects(unquote(provider), [])
        blurred = with_effects(unquote(provider), [%Operations.Blur{sigma: unquote(sigma)}])

        [half, exact, double] =
          for scale <- [0.5, 1.0, 2.0] do
            {:ok, expected} = Image.blur(plain, sigma: unquote(sigma) * scale)
            difference(blurred, expected)
          end

        assert exact < half and exact < double
      end
    end

    # The mask image_plug reads Cloudinary's `e_sharpen:200` as.
    for provider <- [:cloudflare, :cloudinary, :imgix, :imagekit] do
      test "#{provider} sharpens about as much as an unsharp mask" do
        mask = [sigma: 2.0, amount: 1 / (1 + 1 / (8 * :math.pi()))]
        plain = with_effects(unquote(provider), [])
        op = struct!(%Operations.Sharpen{method: :unsharp_mask}, mask)
        change = difference(with_effects(unquote(provider), [op]), plain)

        [half, double] =
          for scale <- [0.5, 2.0] do
            options = Keyword.update!(mask, :amount, &(&1 * scale))
            {:ok, expected} = Image.unsharp_mask(plain, options)
            difference(expected, plain)
          end

        assert change > half and change < double
      end
    end

    # Cloudflare's sharpen grows faster than `Image.sharpen/2` above 1.
    for {provider, sigmas} <- [
          cloudflare: [1.0],
          cloudinary: [1.0, 2.0],
          imgix: [1.0, 2.0],
          imagekit: [1.0, 2.0]
        ],
        sigma <- sigmas do
      test "#{provider} sharpens by a sigma of #{sigma}" do
        plain = with_effects(unquote(provider), [])
        sharpened = with_effects(unquote(provider), [%Operations.Sharpen{sigma: unquote(sigma)}])
        change = difference(sharpened, plain)

        [half, double] =
          for scale <- [0.5, 2.0] do
            {:ok, expected} = Image.sharpen(plain, sigma: unquote(sigma) * scale)
            difference(expected, plain)
          end

        assert change > half and change < double
      end
    end

    for provider <- [:cloudflare, :cloudinary, :imgix], gamma <- [0.6, 1.4] do
      test "#{provider} raises each value to the power of 1 / #{gamma}" do
        plain = with_effects(unquote(provider), [])
        adjusted = with_effects(unquote(provider), [%Operations.Adjust{gamma: unquote(gamma)}])

        [reversed, exact, double] =
          for gamma <- [1 / unquote(gamma), unquote(gamma), unquote(gamma) ** 2] do
            difference(adjusted, raised(plain, 1 / gamma))
          end

        assert exact < reversed and exact < double
      end
    end

    for provider <- [:cloudflare, :cloudinary, :imgix], contrast <- [0.6, 1.7] do
      test "#{provider} spreads values from mid-grey by about #{contrast}" do
        plain = with_effects(unquote(provider), [])

        adjusted =
          with_effects(unquote(provider), [%Operations.Adjust{contrast: unquote(contrast)}])

        half = 1 + (unquote(contrast) - 1) / 2

        [weak, about, strong] =
          for multiplier <- [half, unquote(contrast), unquote(contrast) ** 2] do
            difference(adjusted, scaled(plain, multiplier, 128 * (1 - multiplier)))
          end

        assert about < weak and about < strong
      end
    end

    for brightness <- [0.7, 1.4] do
      test "imgix moves mid-grey as a multiplier of #{brightness} does" do
        plain = with_effects(:imgix, [])
        adjusted = with_effects(:imgix, [%Operations.Adjust{brightness: unquote(brightness)}])

        [none, exact, double] =
          for strength <- [0, 1, 2] do
            added = strength * (unquote(brightness) - 1) * 127.5
            difference(adjusted, scaled(plain, 1.0, added))
          end

        assert exact < none / 5 and exact < double / 5
      end
    end

    # Clipped to 0..255, as a CDN's output is.
    defp scaled(image, multiplier, added) do
      {:ok, scaled} = Operation.linear(image, [multiplier], [added], uchar: true)
      scaled
    end

    defp raised(image, exponent) do
      {:ok, unit} = Operation.linear(image, [1 / 255], [0.0])
      {:ok, power} = Operation.math2_const(unit, :VIPS_OPERATION_MATH2_POW, [exponent])
      {:ok, raised} = Operation.linear(power, [255.0], [0.0])
      raised
    end

    defp with_effects(provider, ops) do
      pipeline = %Pipeline{
        operations: [%Operations.Resize{width: 300} | ops],
        output: %Operations.Format{type: :jpeg, quality: 100}
      }

      {:ok, image, _content_type} = fetch_image(demo_url(provider, pipeline))
      image
    end
  end

  describe "a relative side" do
    for provider <- [:cloudinary, :imgix, :imagekit] do
      test "is that part of the image on #{provider}" do
        {width, height} = size_of(unquote(provider), [])
        {:ok, half, _} = fetch_image(demo_url(unquote(provider), resize_by(0.5, 0.25)))
        {:ok, wide, _} = fetch_image(demo_url(unquote(provider), resize_by(1, 0.5)))

        assert_in_delta Image.width(half), width / 2, 1
        assert_in_delta Image.height(half), height / 4, 1
        assert_in_delta Image.width(wide), width, 1
        assert_in_delta Image.height(wide), height / 2, 1
      end
    end

    defp size_of(provider, ops) do
      pipeline = %Pipeline{operations: ops, output: %Operations.Format{type: :jpeg}}
      {:ok, image, _content_type} = fetch_image(demo_url(provider, pipeline))
      {Image.width(image), Image.height(image)}
    end

    defp resize_by(width, height) do
      resize = %Operations.Resize{
        width: {:relative, width, :nearest},
        height: {:relative, height, :nearest},
        fit: :cover
      }

      %Pipeline{operations: [resize], output: %Operations.Format{type: :jpeg}}
    end
  end

  describe "a padded image on Cloudinary" do
    test "is moved by its offset" do
      # The image is 300 by 200 in a box of 300 by 300.
      assert padding_above(gravity: :north) == 0
      assert padding_above(gravity: :north, y_position: {:start, 20}) == 20
      assert padding_above(y_position: {:center_up, 20}) == 70
      assert padding_above(gravity: :south, y_position: {:end, 20}) == 80
    end

    defp padding_above(fields) do
      resize = struct!(%Operations.Resize{width: 300, height: 300, fit: :pad}, fields)
      pipeline = %Pipeline{operations: [resize], output: %Operations.Format{type: :png}}
      {:ok, image, _content_type} = fetch_image(demo_url(:cloudinary, pipeline))

      Enum.find(0..299, fn row ->
        image
        |> Image.get_pixel!(150, row)
        |> Enum.take(3) != [255, 255, 255]
      end)
    end
  end

  describe "Cloudinary effects" do
    test "are all applied, with a trim and with each other" do
      grey = mean_of(%{width: 200, saturation: 0.0})
      bright_grey = mean_of(%{width: 200, saturation: 0.0, brightness: 1.4, trim: true})

      assert [level, level, level] = Enum.map(grey, &round/1)
      assert [bright, bright, bright] = Enum.map(bright_grey, &round/1)
      assert bright > level + 10
    end

    test "a saturation of 0 weights the channels by how bright they look" do
      [red, green, blue] = mean_of(%{width: 200})
      [grey, grey, grey] = mean_of(%{width: 200, saturation: 0.0})

      assert_in_delta grey, 0.2126 * red + 0.7152 * green + 0.0722 * blue, 1.5
    end

    defp mean_of(attributes) do
      pipeline = Image.Components.build_pipeline(Map.put(attributes, :format, :png))
      {:ok, image, _content_type} = fetch_image(demo_url(:cloudinary, pipeline))
      {:ok, srgb} = Image.to_colorspace(image, :srgb)

      srgb
      |> Image.average!()
      |> Enum.take(3)
    end
  end

  describe "Cloudinary signatures" do
    # The signed URL of an authenticated image in Cloudinary's documentation.
    # Its secret is not public, so this checks what a signature covers, not
    # one of ours.
    @signed "https://res.cloudinary.com/demo/image/authenticated/s--93M3Q7uh--"
    @transformation "c_fill,w_300,h_250/e_grayscale"

    test "cover neither a version nor a query" do
      for path <- [
            "#{@transformation}/sample-authenticated",
            "#{@transformation}/v1234/sample-authenticated",
            "#{@transformation}/sample-authenticated?vsn=d"
          ] do
        assert {:ok, _image, _type} = fetch_image("#{@signed}/#{path}")
      end
    end

    test "cover the transformation" do
      assert {:ok, %{status: 401}} =
               Req.get("#{@signed}/c_fill,w_301,h_250/sample-authenticated", retry: false)
    end
  end

  describe "every format the components accept" do
    for provider <- [:cloudflare, :cloudinary, :imgix, :imagekit],
        format <- [:auto, :avif, :webp, :jpeg, :baseline_jpeg, :png, :gif, :tiff, :jp2, :pdf] do
      test "#{inspect(format)} has an answer from #{provider}" do
        pipeline = Image.Components.build_pipeline(%{width: 100, format: unquote(format)})

        assert {:ok, _image, "image/" <> _} = fetch_image(demo_url(unquote(provider), pipeline))
      end
    end
  end

  describe "adjustments at the ends of their range" do
    for provider <- [:cloudflare, :cloudinary] do
      test "#{provider} turns an image black for a brightness of 0" do
        pipeline = Image.Components.build_pipeline(%{width: 200, brightness: 0, format: :jpeg})
        {:ok, image, _content_type} = fetch_image(demo_url(unquote(provider), pipeline))

        assert Enum.all?(Image.average!(image), &(&1 < 5))
      end
    end

    for provider <- [:cloudflare, :cloudinary, :imgix], value <- [0, 1000] do
      test "#{provider} accepts every adjustment of #{value}" do
        for field <- [:brightness, :contrast, :saturation, :gamma] do
          pipeline = %Pipeline{
            operations: [
              %Operations.Resize{width: 100},
              struct!(Operations.Adjust, [{field, unquote(value)}])
            ],
            output: nil
          }

          assert {:ok, _image, _content_type} =
                   fetch_image(demo_url(unquote(provider), pipeline))
        end
      end
    end
  end

  describe "padding colour" do
    for provider <- [:cloudflare, :cloudinary, :imgix, :imagekit] do
      test "#{provider} pads in white when no colour is given" do
        pipeline =
          Image.Components.build_pipeline(%{width: 300, height: 60, fit: :pad, format: :png})

        {:ok, image, _content_type} = fetch_image(demo_url(unquote(provider), pipeline))

        assert_dimensions(image, expected_width: 300, expected_height: 60)
        assert {:ok, [red, green, blue | alpha]} = Image.get_pixel(image, 0, 0)
        assert red > 240 and green > 240 and blue > 240
        assert alpha in [[], [255]]
      end
    end

    for provider <- [:cloudflare, :cloudinary, :imgix, :imagekit] do
      test "#{provider} pads with a half-transparent colour" do
        pipeline = %Pipeline{
          operations: [
            %Operations.Resize{width: 300, height: 60, fit: :pad, background: "#ff000080"}
          ],
          output: %Operations.Format{type: :png}
        }

        {:ok, image, _content_type} = fetch_image(demo_url(unquote(provider), pipeline))

        assert_dimensions(image, expected_width: 300, expected_height: 60)
        assert {:ok, [red, green, blue, alpha]} = Image.get_pixel(image, 0, 0)
        assert red > 200 and green < 60 and blue < 60
        assert alpha in 100..160
      end
    end
  end

  # The ImageKit demo source is 600x600.
  describe "ImageKit fit" do
    test "outside covers a 300x60 box without cropping" do
      pipeline = Image.Components.build_pipeline(%{width: 300, height: 60, fit: :outside})
      {:ok, image, _content_type} = fetch_image(demo_url(:imagekit, pipeline))

      assert_dimensions(image, expected_width: 300, expected_height: 300)
    end

    test "contain fits a 300x60 box" do
      pipeline = Image.Components.build_pipeline(%{width: 300, height: 60, fit: :contain})
      {:ok, image, _content_type} = fetch_image(demo_url(:imagekit, pipeline))

      assert_dimensions(image, expected_width: 60, expected_height: 60)
    end

    test "extract and its crop placements each cut a different 300x60 region" do
      images =
        for gravity <- [:center, {:crop_offset, 10, 20}, {:crop_center, 150, 250}] do
          attrs = %{width: 300, height: 60, fit: :extract, gravity: gravity, format: :png}
          pipeline = Image.Components.build_pipeline(attrs)
          {:ok, image, _content_type} = fetch_image(demo_url(:imagekit, pipeline))
          assert_dimensions(image, expected_width: 300, expected_height: 60)
          Image.get_pixel(image, 150, 30)
        end

      assert images
             |> Enum.uniq()
             |> length() == 3
    end
  end

  # imgix turns counter-clockwise and zooms to fill the frame, so the
  # clockwise quarter turn it is given is compared with the unrotated
  # image turned each way, zoomed and cropped the same way.
  # A rotation after the resize turns the resized image, so a 400x300
  # cover becomes 300x400; one before it is fitted to the box.
  for provider <- [:cloudinary, :imagekit],
      {before_resize, width, height} <- [{false, 300, 400}, {true, 400, 300}] do
    test "#{provider} rotates #{if before_resize, do: "before", else: "after"} the resize" do
      pipeline = %Pipeline{
        operations: [
          %Operations.Resize{width: 400, height: 300, fit: :cover},
          %Operations.Rotate{angle: 90, before_resize: unquote(before_resize)}
        ]
      }

      {:ok, image, _} = fetch_image(demo_url(unquote(provider), pipeline))
      assert_dimensions(image, expected_width: unquote(width), expected_height: unquote(height))
    end
  end

  # `orient` replaces the EXIF orientation, so it turns the frame: at
  # width 400 the turned image is as tall as the plain one is wide over
  # its height, times 400.
  test "imgix orient turns the frame" do
    plain = %Pipeline{operations: [%Operations.Resize{width: 400}]}

    turned = %Pipeline{
      operations: [%Operations.Orientation{value: 6}, %Operations.Resize{width: 400}]
    }

    {:ok, plain_image, _} = fetch_image(demo_url(:imgix, plain))
    {:ok, turned_image, _} = fetch_image(demo_url(:imgix, turned))

    expected_height = round(400 * 400 / Image.height(plain_image))
    assert_dimensions(turned_image, expected_width: 400, expected_height: expected_height)
  end

  test "Cloudinary accepts a_ignore" do
    pipeline = %Pipeline{
      operations: [%Operations.Orientation{value: 1}, %Operations.Resize{width: 300}]
    }

    {:ok, image, _} = fetch_image(demo_url(:cloudinary, pipeline))
    assert_dimensions(image, expected_width: 300, expected_height: 200)
  end

  test "imgix turns a rotation clockwise" do
    plain = Image.Components.build_pipeline(%{width: 400, format: :png})
    rotated = Image.Components.build_pipeline(%{width: 400, rotate: 90, format: :png})

    {:ok, plain_image, _} = fetch_image(demo_url(:imgix, plain))
    {:ok, rotated_image, _} = fetch_image(demo_url(:imgix, rotated))

    assert difference(rotated_image, turned(plain_image, 90)) <
             difference(rotated_image, turned(plain_image, -90))
  end

  # The demo sources have no border to trim, so the check is that each
  # CDN accepts the trim the components write.
  for provider <- [:cloudinary, :imgix, :imagekit] do
    test "#{provider} accepts a trim" do
      pipeline = Image.Components.build_pipeline(%{width: 200, trim: true})
      {:ok, image, content_type} = fetch_image(demo_url(unquote(provider), pipeline))

      assert content_type =~ ~r{^image/}
      assert Image.width(image) == 200
    end
  end

  # The Cloudinary demo source is 864x576 and the imgix one 2560x1920.
  describe "scale-up and the pads that never enlarge" do
    test "Cloudinary :scale_up enlarges only a source smaller than the box" do
      larger = Image.Components.build_pipeline(%{width: 3000, height: 3000, fit: :scale_up})
      smaller = Image.Components.build_pipeline(%{width: 300, height: 300, fit: :scale_up})

      {:ok, enlarged, _} = fetch_image(demo_url(:cloudinary, larger))
      {:ok, unchanged, _} = fetch_image(demo_url(:cloudinary, smaller))

      assert_dimensions(enlarged, expected_width: 3000, expected_height: 2000)
      assert_dimensions(unchanged, expected_width: 864, expected_height: 576)
    end

    for {provider, width, height, source} <- [
          {:cloudinary, 3000, 600, {864, 576}},
          {:imgix, 6000, 4000, {2560, 1920}}
        ] do
      test "#{provider} :pad_scale_down pads the source without enlarging it" do
        {source_width, source_height} = unquote(source)

        pipeline =
          Image.Components.build_pipeline(%{
            width: unquote(width),
            height: unquote(height),
            fit: :pad_scale_down,
            background: "#ff0000",
            format: :png
          })

        {:ok, image, _} = fetch_image(demo_url(unquote(provider), pipeline))
        assert_dimensions(image, expected_width: unquote(width), expected_height: unquote(height))

        {:ok, {_left, _top, content_width, content_height}} =
          Image.find_trim(Image.flatten!(image), background: [255, 0, 0], threshold: 40)

        assert abs(content_width - source_width) <= 4
        assert abs(content_height - source_height) <= 4
      end
    end
  end

  # Cloudflare's `fit=pad` enlarges, though its documentation says it does
  # not: the 1800x1013 source fills a 2500x2000 box across.
  test "cloudflare :pad enlarges the source to the box" do
    pipeline =
      Image.Components.build_pipeline(%{
        width: 2500,
        height: 2000,
        fit: :pad,
        background: "#ff0000",
        format: :png
      })

    {:ok, image, _} = fetch_image(demo_url(:cloudflare, pipeline))
    assert_dimensions(image, expected_width: 2500, expected_height: 2000)

    {:ok, {_left, _top, content_width, content_height}} =
      Image.find_trim(Image.flatten!(image), background: [255, 0, 0], threshold: 40)

    assert content_width == 2500
    assert abs(content_height - 1407) <= 2
  end

  # A 1200x300 box pads the width and cuts a centred 300 from the height
  # of ImageKit's 600x600 source and Cloudinary's 864x576 one.
  for {provider, source_width} <- [imagekit: 600, cloudinary: 864] do
    test "#{provider} :pad_extract keeps the box without scaling" do
      pipeline =
        Image.Components.build_pipeline(%{
          width: 1200,
          height: 300,
          fit: :pad_extract,
          background: "#ff0000",
          format: :png
        })

      {:ok, image, _} = fetch_image(demo_url(unquote(provider), pipeline))
      assert_dimensions(image, expected_width: 1200, expected_height: 300)

      {:ok, {left, _top, content_width, content_height}} =
        Image.find_trim(Image.flatten!(image), background: [255, 0, 0], threshold: 40)

      assert abs(content_width - unquote(source_width)) <= 4
      assert abs(left - div(1200 - unquote(source_width), 2)) <= 4
      assert content_height == 300
    end
  end

  for provider <- [:cloudflare, :cloudinary, :imgix, :imagekit] do
    test "#{provider} :pad_extract with one side is a plain resize" do
      provider = unquote(provider)

      for width <- [200, 3000] do
        image = fetch_fit(provider, width, nil, :pad_extract, :center)
        plain = fetch_fit(provider, width, nil, :contain, :center)

        assert Image.width(image) == width
        assert Image.shape(image) == Image.shape(plain)
        assert mean_difference(image, plain) < 1
      end
    end
  end

  # ImageKit's source is 600x600 and Cloudinary's 864x576. Both cut a section
  # short where it runs past the edge and pad what is left in the middle.
  for {provider, width, height} <- [{:imagekit, 600, 600}, {:cloudinary, 864, 576}] do
    test "#{provider} :pad_extract places its cut by the gravity" do
      provider = unquote(provider)
      {width, height} = {unquote(width), unquote(height)}
      whole = fetch_fit(provider, width, height, :extract, :center)

      for {gravity, left, top} <- [
            {:north_west, 0, 0},
            {:south_east, width - 200, height - 200},
            {{:crop_offset, 30, 50}, 30, 50},
            {{:crop_center, 300, 200}, 200, 100}
          ] do
        cut = fetch_fit(provider, 200, 200, :pad_extract, gravity)
        assert closest_place(cut, whole, left, top) == {left, top}
      end

      corner = {:crop_center, width - 10, height - 10}
      short = fetch_fit(provider, 200, 200, :pad_extract, corner)
      content = Image.crop!(short, 45, 45, 110, 110)

      assert closest_place(content, whole, width - 110, height - 110) ==
               {width - 110, height - 110}
    end
  end

  # Of a place and those one pixel from it, the one where the whole image is
  # most like the cut. Both are compressed, so they are never the same.
  defp closest_place(cut, whole, left, top) do
    {width, height} = {Image.width(cut), Image.height(cut)}

    places =
      for x <- (left - 1)..(left + 1),
          y <- (top - 1)..(top + 1),
          x in 0..(Image.width(whole) - width),
          y in 0..(Image.height(whole) - height) do
        {x, y}
      end

    Enum.min_by(places, fn {x, y} ->
      mean_difference(cut, Image.crop!(whole, x, y, width, height))
    end)
  end

  # Cloudinary's source is 864x576. An offset moves the box from where the
  # gravity puts it; a negative one puts it at the top left, cut short.
  # A progressive JPEG has a SOF2 marker and a baseline one SOF0. Each is
  # asked for at a size where the CDN's default would be the other, where
  # it has one: imgix has no JPEG that is never progressive.
  for {provider, scans} <- [
        cloudflare: [baseline: 600],
        cloudinary: [baseline: 600, progressive: 100],
        imgix: [progressive: 100],
        imagekit: [progressive: 100, baseline: 600]
      ] do
    test "#{provider} writes a JPEG that is progressive or baseline as asked" do
      for {scan, width} <- unquote(scans) do
        format = %Operations.Format{type: :jpeg, progressive: scan == :progressive}
        pipeline = %Pipeline{operations: [%Operations.Resize{width: width}], output: format}
        {:ok, %{status: 200, body: body}} = Req.get(demo_url(unquote(provider), pipeline))

        assert jpeg_scan(body) == scan
      end
    end
  end

  defp jpeg_scan(body) do
    if String.contains?(body, <<0xFF, 0xC2>>) do
      :progressive
    else
      :baseline
    end
  end

  # Neither demo image has a face, so a face crop is cut where its fallback
  # gravity puts it.
  for {provider, fallbacks} <- [
        cloudinary: [:north, :center, :auto, {:pixel, 600, 500}],
        imgix: [:center, :north, :south_east, :auto, {:focal, 0.2, 0.9}]
      ] do
    test "#{provider} uses the fallback where no face is found" do
      provider = unquote(provider)

      for fallback <- unquote(Macro.escape(fallbacks)) do
        face = fetch_fit(provider, 300, 100, :cover, :face, face_fallback: fallback)
        expected = fetch_fit(provider, 300, 100, :cover, fallback)
        assert mean_difference(face, expected) < 1
      end
    end
  end

  test "cloudinary :extract is moved from its gravity by its offsets" do
    whole = fetch_fit(:cloudinary, 864, 576, :extract, :center)

    for {gravity, x_position, y_position, left, top} <- [
          {:north, {:center_up, 10}, {:start, 20}, 292, 20},
          {:south_east, {:end, 10}, {:end, 20}, 554, 496},
          {:east, {:start, -5}, {:start, 7}, 0, 7}
        ] do
      cut =
        fetch_fit(:cloudinary, 300, 60, :extract, gravity,
          x_position: x_position,
          y_position: y_position
        )

      assert closest_place(cut, whole, left, top) == {left, top}
    end
  end

  defp fetch_fit(provider, width, height, fit, gravity, fields \\ []) do
    resize = %Operations.Resize{width: width, height: height, fit: fit, gravity: gravity}
    resize = struct!(resize, fields)
    pipeline = %Pipeline{operations: [resize], output: %Operations.Format{type: :png}}
    {:ok, image, _content_type} = fetch_image(demo_url(provider, pipeline))

    image
    |> Image.flatten!()
    |> Image.to_colorspace!(:srgb)
  end

  defp mean_difference(first, second) do
    {:ok, difference} = Operation.subtract(first, second)
    {:ok, distance} = Operation.abs(difference)
    {:ok, mean} = Operation.avg(distance)
    mean
  end

  describe "fits that never enlarge" do
    test "Cloudinary :crop returns a source smaller than the box at its own size" do
      pipeline = Image.Components.build_pipeline(%{width: 3000, height: 600, fit: :crop})
      {:ok, image, _content_type} = fetch_image(demo_url(:cloudinary, pipeline))

      assert_dimensions(image, expected_width: 864, expected_height: 576)
    end

    test "Cloudinary :extract cuts an unscaled region at the offset" do
      placed =
        Image.Components.build_pipeline(%{
          width: 300,
          height: 60,
          fit: :extract,
          gravity: {:crop_offset, 100, 100},
          format: :png
        })

      centred =
        Image.Components.build_pipeline(%{width: 300, height: 60, fit: :extract, format: :png})

      {:ok, placed_image, _} = fetch_image(demo_url(:cloudinary, placed))
      {:ok, centred_image, _} = fetch_image(demo_url(:cloudinary, centred))

      assert_dimensions(placed_image, expected_width: 300, expected_height: 60)
      assert Image.get_pixel(placed_image, 150, 30) != Image.get_pixel(centred_image, 150, 30)
    end

    test "imgix :crop crops to the aspect ratio without enlarging" do
      pipeline = Image.Components.build_pipeline(%{width: 3000, height: 600, fit: :crop})
      {:ok, image, _content_type} = fetch_image(demo_url(:imgix, pipeline))

      assert_dimensions(image, expected_width: 2560, expected_height: 512)
    end
  end

  defp turned(image, angle) do
    {:ok, rotated} = Image.rotate(Image.flatten!(image), angle)

    {:ok, zoomed} =
      Image.thumbnail(rotated, "#{Image.width(image)}x#{Image.height(image)}", crop: :center)

    zoomed
  end

  defp difference(image, other) do
    {:ok, diff} = Operation.subtract(Image.flatten!(image), other)
    {:ok, absolute} = Operation.abs(diff)
    {:ok, mean} = Operation.avg(absolute)
    mean
  end

  defp demo_url(provider, pipeline, query \\ "")

  defp demo_url(:cloudflare, pipeline, query) do
    URL.cloudflare(pipeline,
      source_path: "/core-services-preview.png" <> query,
      host: "https://developers.cloudflare.com"
    )
  end

  defp demo_url(:cloudinary, pipeline, query) do
    URL.cloudinary(pipeline,
      source_path: "/sample.jpg" <> query,
      host: "https://res.cloudinary.com",
      cloudinary_account: "demo"
    )
  end

  defp demo_url(:imgix, pipeline, query) do
    URL.imgix(pipeline, source_path: "/frog.jpg" <> query, host: "https://assets.imgix.net")
  end

  defp demo_url(:imagekit, pipeline, query) do
    URL.imagekit(pipeline,
      source_path: "/medium_cafe_B1iTdD0C.jpg" <> query,
      host: "https://ik.imagekit.io",
      imagekit_endpoint: "demo"
    )
  end

  # ── helpers ─────────────────────────────────────────────────────

  # Whether a body is a JPEG XL: a bare codestream (Cloudinary) or one in its
  # container (imgix).
  defp jxl?(<<0xFF, 0x0A, _::binary>>) do
    true
  end

  defp jxl?(<<0, 0, 0, 12, "JXL ", 0x0D, 0x0A, 0x87, 0x0A, _::binary>>) do
    true
  end

  defp jxl?(_body) do
    false
  end

  defp fetch_image(url) do
    case Req.get(url, retry: false, receive_timeout: 15_000) do
      {:ok, %{status: 200, body: body, headers: headers}} when is_binary(body) ->
        ct = content_type(headers)

        case Image.from_binary(body) do
          {:ok, image} -> {:ok, image, ct}
          {:error, reason} -> flunk("Image.from_binary failed for #{url}: #{inspect(reason)}")
        end

      {:ok, %{status: status, body: body}} ->
        flunk("""
        Live CDN returned non-200 for #{url}:
          status: #{status}
          body:   #{inspect(String.slice(IO.iodata_to_binary([body]), 0, 200))}
        """)

      {:error, reason} ->
        flunk("Network error fetching #{url}: #{inspect(reason)}")
    end
  end

  defp content_type(headers) do
    headers
    |> Enum.find_value(fn
      {"content-type", v} -> v
      {"Content-Type", v} -> v
      _ -> nil
    end)
    |> case do
      nil -> ""
      [v | _] -> v
      v when is_binary(v) -> v
    end
  end

  defp assert_dimensions(image, expectations) do
    width = Image.width(image)
    height = Image.height(image)

    if expected = Keyword.get(expectations, :expected_width) do
      assert_in_delta width, expected, 2, "expected width near #{expected}, got #{width}"
    end

    if expected = Keyword.get(expectations, :expected_height) do
      assert_in_delta height, expected, 2, "expected height near #{expected}, got #{height}"
    end
  end
end
