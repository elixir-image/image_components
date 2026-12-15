defmodule Image.Components.RoundTripTest do
  @moduledoc """
  Property-based round-trip tests: project a `Pipeline` to a URL via
  `Image.Components.URL.<provider>/2`, extract the options segment,
  parse it back via the matching `image_plug` provider, and assert
  the resulting Pipeline equals the input.

  This catches projector/parser drift inside the codebase — cases
  where a parser token was added without the symmetric projector
  emit (or vice versa) — but does not validate against the real
  CDN's URL grammar. For real-CDN validation see
  `live_cdn_test.exs` and `cross_sdk_test.exs`.

  Tagged `:round_trip`; included by default. Run only the round-trip
  suite with `mix test --only round_trip`.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Image.Components.URL
  alias Image.Plug.Pipeline
  alias Image.Plug.Pipeline.Operations

  alias Image.Plug.Provider.Cloudflare.Options, as: CloudflareOptions
  alias Image.Plug.Provider.Cloudinary.Options, as: CloudinaryOptions
  alias Image.Plug.Provider.ImageKit.Options, as: ImageKitOptions
  alias Image.Plug.Provider.Imgix.Options, as: ImgixOptions

  @moduletag :round_trip

  # Every value of `Operations.Resize.gravity()`, for the gravity table below.
  @providers [:cloudflare, :cloudinary, :imgix, :imagekit]

  # Each relative gravity reaches one provider: Cloudflare's `XxY` is
  # the slack fraction `{:xy, x, y}` and imgix's `fp-x`/`fp-y` the
  # centred focal point `{:focal, x, y}`. The others drop it, so it
  # parses back as centre.
  @relative_gravity_providers %{xy: :cloudflare, focal: :imgix}
  @corners [:north_east, :north_west, :south_east, :south_west]
  @named_gravities [:auto, :face, :center, :north, :south, :east, :west] ++ @corners
  @slack_point {:xy, 0.25, 0.75}
  @focal_point {:focal, 0.25, 0.75}

  # A focal point in source pixels, which only Cloudinary takes.
  @pixel_focal_point {:pixel, 216, 432}

  # A crop's top-left corner or centre in pixels, which only ImageKit
  # takes (`x-`/`y-` and `xc-`/`yc-`).
  @crop_placements [{:crop_offset, 10, 20}, {:crop_center, 150, 250}]

  # Cloudflare's grammar has no corner names, so a corner is written as
  # the focal point at that corner and parses back as `{:xy, _, _}`.
  @cloudflare_corners %{
    north_west: {:xy, 0.0, 0.0},
    north_east: {:xy, 1.0, 0.0},
    south_west: {:xy, 0.0, 1.0},
    south_east: {:xy, 1.0, 1.0}
  }

  # Generators are scoped per provider — every value avoids the
  # provider's default so no token gets dropped on emit. Without
  # this discipline the round-trip would lose the field on the
  # projection step and the parsed pipeline would legitimately
  # differ from the input (a "missing token = default value"
  # invariant).

  defp resize_generator(provider) do
    gen all(
          width <- one_of([constant(nil), integer(50..2000)]),
          height <- one_of([constant(nil), integer(50..2000)]),
          fit <- non_default_fit(provider),
          gravity <- gravity_generator(provider, fit, width || height),
          dpr <- integer(1..3),
          background <- pad_background_generator()
        ) do
      %Operations.Resize{
        width: width,
        height: height,
        fit: fit,
        gravity: gravity,
        upscale?: true,
        dpr: dpr,
        face_zoom: 0.0,
        background: background
      }
    end
  end

  # The padding colour: white, transparent, or an opaque hex colour.
  defp pad_background_generator do
    one_of([
      constant(nil),
      constant(:transparent),
      map(integer(0..0xFFFFFF), &("#" <> String.pad_leading(Integer.to_string(&1, 16), 6, "0")))
    ])
  end

  # Per-provider safe fit set — only values that round-trip
  # idempotently. Several IR fit values collide on the wire
  # because the CDN URL grammars have fewer fit tokens than the
  # IR's six. For example Cloudflare's `scale-down` token decodes
  # to `:contain` (the IR default), so projecting `:scale_down`
  # and parsing back yields `:contain` — a documented lossy
  # mapping in the conformance guide. Excluded here because the
  # round-trip property only holds for the safe subset.
  defp non_default_fit(:cloudflare),
    do:
      member_of([
        :contain,
        :scale_down,
        :cover,
        :crop,
        :pad,
        :squeeze,
        :aspect_crop,
        :scale_up
      ])

  defp non_default_fit(:cloudinary),
    do:
      member_of([
        :cover,
        :crop,
        :extract,
        :pad,
        :pad_scale_down,
        :pad_unscaled,
        :scale_down,
        :scale_up,
        :squeeze
      ])

  defp non_default_fit(:imgix),
    do:
      member_of([:cover, :aspect_crop, :pad, :pad_scale_down, :pad_extend, :scale_down, :squeeze])

  defp non_default_fit(:imagekit),
    do: member_of([:pad, :scale_down, :squeeze, :outside, :extract, :pad_extract])

  # Cloudinary takes `:auto` and `:face` only where a fit crops to a size,
  # so the builder leaves them out of any other URL.
  defp gravity_generator(:cloudinary, fit, size)
       when fit not in [:cover, :crop, :extract] or is_nil(size) do
    member_of([:north, :south, :east, :west])
  end

  defp gravity_generator(_provider, _fit, _size) do
    member_of([:auto, :face, :north, :south, :east, :west])
  end

  defp format_generator do
    gen all(
          type <- member_of([:auto, :jpeg, :png, :webp, :avif]),
          quality <- integer(1..100)
        ) do
      %Operations.Format{
        type: type,
        quality: quality,
        metadata: :copyright,
        anim?: true,
        dpr: 1
      }
    end
  end

  describe "Cloudflare" do
    property "Resize round-trips" do
      check all(
              resize <- resize_generator(:cloudflare),
              output <- format_generator()
            ) do
        pipeline = %Pipeline{operations: [resize], output: output}

        url = URL.cloudflare(pipeline, source_path: "/x.jpg")
        assert {:ok, parsed} = parse_cloudflare(url)

        assert_resize_equiv(parsed, resize)
      end
    end

    property "Blur round-trips" do
      check all(sigma <- float(min: 0.5, max: 20.0)) do
        pipeline = %Pipeline{operations: [%Operations.Blur{sigma: sigma}], output: nil}
        url = URL.cloudflare(pipeline, source_path: "/x.jpg")
        assert {:ok, parsed} = parse_cloudflare(url)

        # Cloudflare's `blur` is a whole number, so the sigma comes
        # back within its rounding.
        assert blur = Enum.find(parsed.operations, &match?(%Operations.Blur{}, &1))
        assert_in_delta blur.sigma, sigma, 1.0
      end
    end
  end

  describe "Cloudinary" do
    property "Resize round-trips" do
      check all(
              resize <- resize_generator(:cloudinary),
              output <- format_generator()
            ) do
        pipeline = %Pipeline{operations: [resize], output: output}

        url = URL.cloudinary(pipeline, source_path: "/x.jpg")
        assert {:ok, parsed} = parse_cloudinary(url)

        assert_resize_equiv(parsed, resize)
      end
    end

    property "Vignette round-trips" do
      check all(strength <- float(min: 0.05, max: 1.0)) do
        pipeline = %Pipeline{operations: [%Operations.Vignette{strength: strength}], output: nil}
        url = URL.cloudinary(pipeline, source_path: "/x.jpg")
        assert {:ok, parsed} = parse_cloudinary(url)

        assert vignette = Enum.find(parsed.operations, &match?(%Operations.Vignette{}, &1))
        # Cloudinary's vignette is N% (0..100); we project as
        # round(strength * 100), the parser inverts as N/100.
        assert_in_delta vignette.strength, strength, 0.01
      end
    end
  end

  describe "imgix" do
    property "Resize round-trips" do
      check all(
              resize <- resize_generator(:imgix),
              output <- format_generator()
            ) do
        pipeline = %Pipeline{operations: [resize], output: output}

        url = URL.imgix(pipeline, source_path: "/x.jpg")
        assert {:ok, parsed} = parse_imgix(url)

        assert_resize_equiv(parsed, resize, drop_face_zoom: true)
      end
    end

    property "Adjust round-trips" do
      check all(
              brightness <- float(min: 0.5, max: 1.99),
              contrast <- float(min: 0.5, max: 1.99)
            ) do
        adjust = %Operations.Adjust{
          brightness: brightness,
          contrast: contrast,
          saturation: 1.0,
          gamma: 1.0
        }

        url = URL.imgix(%Pipeline{operations: [adjust], output: nil}, source_path: "/x.jpg")
        assert {:ok, parsed} = parse_imgix(url)

        assert parsed_adjust = Enum.find(parsed.operations, &match?(%Operations.Adjust{}, &1))
        # image_plug reads `bri=N` as imgix's own strength of 1 + N / 100.
        # imgix adds it, so the URL carries half of a multiplier. See
        # url_test for the exact URLs.
        assert_in_delta parsed_adjust.brightness, 1 + (brightness - 1) / 2, 0.02
        assert_in_delta parsed_adjust.contrast, contrast, 0.02
      end
    end
  end

  describe "ImageKit" do
    property "Resize (no adjust ops — ImageKit drops them) round-trips" do
      check all(
              resize <- resize_generator(:imagekit),
              output <- format_generator()
            ) do
        pipeline = %Pipeline{operations: [resize], output: output}

        url = URL.imagekit(pipeline, source_path: "/x.jpg")
        assert {:ok, parsed} = parse_imagekit(url)

        assert_resize_equiv(parsed, resize)
      end
    end
  end

  describe "a size read from a URL" do
    test "is written back with its relative sides and padding offset" do
      for {provider, options} <- [
            {:cloudinary, "w_300,h_273,c_pad,g_north,y_20,b_white"},
            {:cloudinary, "w_300,h_200,c_lpad,g_south_east,x_10,y_-5,b_white"},
            {:cloudinary, "w_300,h_200,c_mpad,x_7,b_white"},
            {:cloudinary, "w_0.5,h_0.5,c_pad,x_0.1,b_white"},
            {:cloudinary, "w_0.5,h_0.25,c_fill"},
            {:cloudinary, "w_0.5,h_0.25,c_fill,g_xy_center,x_0.1,y_0.2"},
            {:cloudinary, "w_0.5,h_0.5,dpr_2,c_scale"},
            {:cloudinary, "w_0.5,h_0.5,c_crop,x_0.1,y_0.2"},
            {:imgix, "w=0.5"},
            {:imgix, "w=0.33333&h=200&fit=crop"},
            {:imagekit, "w-0.5"},
            {:imagekit, "w-0.5,ar-16-9"},
            {:imagekit, "h-0.25,ar-3-2"},
            {:imagekit, "w-0.5,h-200"}
          ] do
        assert_written_back(provider, options)
      end
    end
  end

  # Every value of `Operations.Resize.gravity()` through every projector.
  # These start from the URL: each level of each provider's blur, sharpen and
  # adjustments is written back as it was read.
  describe "blur, sharpen and adjustments" do
    test "Cloudflare" do
      for level <- Enum.concat([1..250//7, [250]]) do
        assert_written_back(:cloudflare, "blur=#{level}")
      end

      for level <- ["0.1", "0.5", "1", "2", "2.5", "10"] do
        assert_written_back(:cloudflare, "sharpen=#{level}")
      end
    end

    test "Cloudinary" do
      for effect <- ["e_blur", "e_sharpen"], level <- Enum.concat([2..2000//37, [2000]]) do
        assert_written_back(:cloudinary, "#{effect}:#{level}")
      end

      assert_written_back(:cloudinary, "e_sharpen")
    end

    test "Cloudinary adjustments" do
      for {effect, levels} <- [
            {"e_brightness", [-99, 100, 200 | Enum.to_list(-95..95//10)]},
            {"e_contrast", [-100, 100 | Enum.to_list(-95..95//10)]},
            {"e_saturation", [-150, -100, 100, 250 | Enum.to_list(-95..95//10)]},
            {"e_gamma", [-50, 150 | Enum.to_list(-45..145//10)]}
          ],
          level <- levels do
        assert_written_back(:cloudinary, "#{effect}:#{level}")
      end

      assert_written_back(:cloudinary, "e_grayscale")
      assert_written_back(:cloudinary, "e_brightness:40/e_contrast:50")
    end

    test "imgix adjustments" do
      for key <- ["bri", "con", "sat", "gam"],
          level <- [-150, -100, 12.5, -0.25, 100, 250 | Enum.to_list(-95..95//10)] do
        assert_written_back(:imgix, "#{key}=#{level}")
      end

      assert_written_back(:imgix, "bri=20&con=40&sat=-30&gam=50")

      for tint <- ["monochrome=ff8000", "monochrome=80ff8000", "monochrome=01ff8000"] do
        assert_written_back(:imgix, tint)
      end
    end

    test "Cloudflare adjustments" do
      for key <- ["brightness", "contrast", "saturation", "gamma"],
          level <- ["0.5", "0.75", "1.4", "2.5"] do
        assert_written_back(:cloudflare, "#{key}=#{level}")
      end
    end

    test "imgix" do
      for level <- Enum.concat([7..2000//37, [997, 1250, 2000]]) do
        assert_written_back(:imgix, "blur=#{level}")
        assert_written_back(:imgix, "sharp=#{level}")
      end
    end

    test "ImageKit" do
      for level <- 1..10 do
        assert_written_back(:imagekit, "e-sharpen-#{level}")
        assert_written_back(:imagekit, "bl-#{level * 10}")
      end

      for effect <- ["e-sharpen", "e-usm-2-2-0.8-0.024", "e-usm-0-1.5-1-0", "e-usm-2000-5-1-0"] do
        assert_written_back(:imagekit, effect)
      end

      # The defaults of an `e-usm` are written out.
      assert written_back(:imagekit, "e-usm") == "/demo/tr:e-usm-1-1-2-0.004/x.jpg"
    end

    test "a level of 0 is written as no effect" do
      for {provider, options} <- [
            cloudflare: "blur=0,sharpen=0",
            cloudinary: "e_blur:0/e_sharpen:0",
            imgix: "blur=0&sharp=0",
            imagekit: "e-sharpen-0"
          ] do
        refute written_back(provider, options) =~ ~r/blur|sharp/
      end
    end

    defp assert_written_back(provider, options) do
      expected = %{
        cloudflare: "/cdn-cgi/image/#{options}/x.jpg",
        cloudinary: "/demo/image/upload/#{options}/x.jpg",
        imgix: "/x.jpg?#{options}",
        imagekit: "/demo/tr:#{options}/x.jpg"
      }

      assert written_back(provider, options) == expected[provider]
    end

    defp written_back(provider, options) do
      {:ok, pipeline} = parse_options(provider, options)
      apply(URL, provider, [%{pipeline | output: nil}, [source_path: "/x.jpg"]])
    end

    defp parse_options(:cloudflare, options) do
      CloudflareOptions.parse(options)
    end

    defp parse_options(:cloudinary, options) do
      CloudinaryOptions.parse(options)
    end

    defp parse_options(:imgix, options) do
      ImgixOptions.parse(options)
    end

    defp parse_options(:imagekit, options) do
      ImageKitOptions.parse(options)
    end
  end

  describe "gravity" do
    for provider <- @providers,
        gravity <-
          @named_gravities ++ [@slack_point, @focal_point, @pixel_focal_point] ++ @crop_placements do
      test "#{provider} round-trips #{inspect(gravity)}" do
        provider = unquote(provider)
        gravity = unquote(Macro.escape(gravity))

        assert {:ok, parsed} = project_and_parse(provider, gravity)
        assert parsed == expected_gravity(provider, gravity)
      end
    end

    for {form, provider} <- @relative_gravity_providers do
      test "#{provider} accepts integer #{form} coordinates" do
        form = unquote(form)

        assert project_and_parse(unquote(provider), {form, 1, 0}) == {:ok, {form, 1.0, 0.0}}
      end
    end

    test "Cloudinary and ImageKit leave a relative gravity out of the URL" do
      for gravity <- [@slack_point, @focal_point] do
        pipeline = %Pipeline{
          operations: [%Operations.Resize{width: 300, height: 60, fit: :cover, gravity: gravity}],
          output: nil
        }

        assert URL.cloudinary(pipeline, source_path: "/x.jpg") ==
                 "/demo/image/upload/w_300,h_60,c_fill/x.jpg"

        refute URL.imagekit(pipeline, source_path: "/x.jpg") =~ ~r/fo-|x-|y-/
      end
    end

    for provider <- @providers do
      test "#{provider} drops an invalid focal point" do
        for gravity <- [
              {:xy, 1.5, 0.5},
              {:xy, -0.1, 0.5},
              {:xy, "a", 0.5},
              {:focal, 1.5, 0.5},
              {:focal, -0.1, 0.5},
              {:focal, nil, 0.5},
              {:pixel, -1, 0},
              {:pixel, 1.5, 2},
              {:crop_offset, -1, 0},
              {:crop_center, 1.5, 2},
              :bogus
            ] do
          assert {:ok, :center} = project_and_parse(unquote(provider), gravity)
        end
      end
    end
  end

  # ImageKit's crop strategies are `c-` and its crop modes `cm-`; its
  # default, `maintain_ratio`, is a cover.
  describe "ImageKit fit" do
    for {fit, token} <- [
          contain: "c-at_max_enlarge",
          scale_down: "c-at_max",
          squeeze: "c-force",
          outside: "c-at_least",
          extract: "cm-extract",
          pad: "cm-pad_resize"
        ] do
      test "writes #{inspect(fit)} as #{token} and parses it back" do
        resize = %Operations.Resize{width: 300, height: 60, fit: unquote(fit)}
        url = URL.imagekit(%Pipeline{operations: [resize]}, source_path: "/x.jpg")

        assert url =~ unquote(token)
        assert {:ok, parsed} = parse_imagekit(url)
        assert %Operations.Resize{fit: unquote(fit)} = find_op(parsed, Operations.Resize)
      end
    end

    test "writes no crop strategy for a cover, or for a contain with one dimension" do
      for resize <- [
            %Operations.Resize{width: 300, height: 60, fit: :cover},
            %Operations.Resize{width: 300, fit: :contain},
            %Operations.Resize{height: 60, fit: :contain}
          ] do
        refute URL.imagekit(%Pipeline{operations: [resize]}, source_path: "/x.jpg") =~ ~r/\bcm?-/
      end
    end

    test "places an extract by its top-left corner in the original" do
      resize = %Operations.Resize{
        width: 300,
        height: 60,
        fit: :extract,
        gravity: {:crop_offset, 10, 20}
      }

      url = URL.imagekit(%Pipeline{operations: [resize]}, source_path: "/x.jpg")

      assert url =~ "cm-extract,x-10,y-20"
      assert {:ok, parsed} = parse_imagekit(url)
      assert find_op(parsed, Operations.Resize).gravity == {:crop_offset, 10, 20}
    end
  end

  test "Cloudinary round-trips an extract placed by its top-left corner" do
    resize = %Operations.Resize{
      width: 300,
      height: 60,
      fit: :extract,
      gravity: {:crop_offset, 10, 20}
    }

    assert {:ok, parsed} = parse_url(:cloudinary, %Pipeline{operations: [resize]})

    assert %Operations.Resize{fit: :extract, gravity: {:crop_offset, 10, 20}} =
             find_op(parsed, Operations.Resize)
  end

  test "a progressive or baseline JPEG comes back as it was asked for" do
    for {provider, progressive, expected} <- [
          {:cloudinary, true, %{type: :jpeg, progressive: true}},
          {:cloudinary, false, %{type: :jpeg, progressive: false}},
          {:imgix, true, %{type: :jpeg, progressive: true}},
          {:imagekit, true, %{type: :jpeg, progressive: true}},
          {:cloudflare, false, %{type: :baseline_jpeg}},
          {:cloudinary, {:above_pixels, 16_384}, %{type: :jpeg, progressive: true}}
        ] do
      output = %Operations.Format{type: :jpeg, progressive: progressive, quality: 80}
      assert {:ok, parsed} = parse_url(provider, %Pipeline{operations: [], output: output})
      assert Map.take(parsed.output, Map.keys(expected)) == expected
    end
  end

  test "a JPEG XL comes back as it was asked for on Cloudinary and imgix" do
    for provider <- [:cloudinary, :imgix] do
      output = %Operations.Format{type: :jxl, quality: 80}
      assert {:ok, parsed} = parse_url(provider, %Pipeline{operations: [], output: output})
      assert %Operations.Format{type: :jxl, quality: 80} = parsed.output
    end
  end

  test "Cloudinary and imgix round-trip the gravity used where no face is found" do
    for {provider, fallbacks} <- [
          cloudinary: [:north, :center, :auto, {:pixel, 600, 500}],
          imgix: [:center, :north, :south_east, :auto, {:focal, 0.2, 0.9}]
        ],
        fallback <- fallbacks do
      resize = %Operations.Resize{
        width: 300,
        height: 100,
        fit: :cover,
        gravity: :face,
        face_fallback: fallback
      }

      assert {:ok, parsed} = parse_url(provider, %Pipeline{operations: [resize]})

      assert %Operations.Resize{gravity: :face, face_fallback: ^fallback} =
               find_op(parsed, Operations.Resize)
    end
  end

  test "Cloudinary round-trips an extract moved from where its gravity puts it" do
    for {gravity, x_position, y_position} <- [
          {:north, {:center_up, 10}, {:start, 20}},
          {:south_east, {:end, 10}, {:end, 20}},
          {:west, {:start, 5}, {:center_up, 0}},
          {:east, {:start, -5}, {:start, 7}}
        ] do
      resize = %Operations.Resize{
        width: 300,
        height: 60,
        fit: :extract,
        gravity: gravity,
        x_position: x_position,
        y_position: y_position
      }

      assert {:ok, parsed} = parse_url(:cloudinary, %Pipeline{operations: [resize]})

      assert %Operations.Resize{
               fit: :extract,
               gravity: ^gravity,
               x_position: ^x_position,
               y_position: ^y_position
             } =
               find_op(parsed, Operations.Resize)
    end
  end

  # Rotate, trim and background, which the components now take as
  # attributes. Only a quarter turn is common to every parser.
  describe "rotate, trim and background" do
    for provider <- @providers, angle <- [90, 180, 270] do
      test "#{provider} round-trips a #{angle} degree rotation" do
        pipeline = %Pipeline{operations: [%Operations.Rotate{angle: unquote(angle)}]}

        assert {:ok, parsed} = parse_url(unquote(provider), pipeline)
        assert %Operations.Rotate{angle: unquote(angle)} = find_op(parsed, Operations.Rotate)
      end
    end

    for {provider, angle} <- [cloudinary: 23, imgix: 22.5, imagekit: 22.5] do
      test "#{provider} round-trips a 22.5 degree rotation as #{angle}" do
        pipeline = %Pipeline{operations: [%Operations.Rotate{angle: 22.5}]}

        assert {:ok, parsed} = parse_url(unquote(provider), pipeline)
        assert find_op(parsed, Operations.Rotate).angle == unquote(angle)
      end
    end

    # Cloudinary and ImageKit write a rotation after the resize in a
    # stage of its own, which image_plug reads back as a stage, and one
    # before it in the resize's stage.
    for provider <- [:cloudinary, :imagekit], before_resize <- [true, false], angle <- [90, 45] do
      test "#{provider} round-trips a #{angle} degree rotation with before_resize: #{before_resize}" do
        resize = %Operations.Resize{width: 400, height: 300, fit: :cover, gravity: :west}
        rotate = %Operations.Rotate{angle: unquote(angle), before_resize: unquote(before_resize)}

        assert {:ok, parsed} =
                 parse_url(unquote(provider), %Pipeline{operations: [resize, rotate]})

        assert %Operations.Rotate{angle: unquote(angle)} = find_op(parsed, Operations.Rotate)
        assert rotation_after_resize?(parsed) == not unquote(before_resize)

        assert %Operations.Resize{width: 400, height: 300, fit: :cover, gravity: :west} =
                 find_op(parsed, Operations.Resize)
      end
    end

    for provider <- [:cloudinary, :imagekit] do
      test "#{provider} round-trips the stages of a chained pipeline" do
        first = %Operations.Resize{width: 300, height: 300, fit: :cover}
        second = %Operations.Resize{width: 200, height: 100, fit: :squeeze}

        assert {:ok, parsed} =
                 parse_url(unquote(provider), %Pipeline{
                   operations: [first, %Operations.Stage{}, second]
                 })

        assert [
                 %Operations.Resize{width: 300, height: 300, fit: :cover},
                 %Operations.Stage{},
                 %Operations.Resize{width: 200, height: 100, fit: :squeeze}
               ] =
                 Enum.filter(
                   parsed.operations,
                   &match?(%struct{} when struct in [Operations.Resize, Operations.Stage], &1)
                 )
      end
    end

    test "Cloudinary :pad_extract comes back as a centred crop, then a pad that never scales" do
      resize = %Operations.Resize{
        width: 1200,
        height: 300,
        fit: :pad_extract,
        background: "#ff0000"
      }

      assert {:ok, parsed} = parse_url(:cloudinary, %Pipeline{operations: [resize]})

      assert [
               %Operations.Resize{width: 1200, height: 300, fit: :extract, gravity: :center},
               %Operations.Stage{},
               %Operations.Resize{
                 width: 1200,
                 height: 300,
                 fit: :pad_unscaled,
                 background: "#ff0000"
               }
             ] =
               Enum.filter(
                 parsed.operations,
                 &match?(%struct{} when struct in [Operations.Resize, Operations.Stage], &1)
               )
    end

    # Cloudflare rotates only before resizing, so a turn after the resize
    # comes back as the same turn before a resize to the turned box, with
    # the gravity turned too.
    for {angle, width, height, gravity} <- [
          {90, 300, 400, :north},
          {180, 400, 300, :east},
          {270, 300, 400, :south}
        ] do
      test "Cloudflare writes a #{angle} degree turn after the resize as one before it" do
        resize = %Operations.Resize{width: 400, height: 300, fit: :cover, gravity: :west}
        rotate = %Operations.Rotate{angle: unquote(angle)}

        assert {:ok, parsed} = parse_url(:cloudflare, %Pipeline{operations: [resize, rotate]})

        assert %Operations.Rotate{angle: unquote(angle), before_resize: true} =
                 find_op(parsed, Operations.Rotate)

        assert %Operations.Resize{
                 width: unquote(width),
                 height: unquote(height),
                 gravity: unquote(gravity)
               } =
                 find_op(parsed, Operations.Resize)
      end
    end

    test "Cloudflare turns a focal point with the image" do
      resize = %Operations.Resize{width: 400, height: 300, fit: :cover, gravity: {:xy, 0.25, 0.0}}

      assert {:ok, parsed} =
               parse_url(:cloudflare, %Pipeline{
                 operations: [resize, %Operations.Rotate{angle: 90}]
               })

      assert %Operations.Resize{gravity: {:xy, x, y}} = find_op(parsed, Operations.Resize)
      assert_in_delta x, 1.0, 0.01
      assert_in_delta y, 0.25, 0.01
    end

    test "imgix round-trips every EXIF orientation" do
      for value <- 1..8 do
        pipeline = %Pipeline{operations: [%Operations.Orientation{value: value}]}

        assert {:ok, parsed} = parse_url(:imgix, pipeline)
        assert %Operations.Orientation{value: ^value} = find_op(parsed, Operations.Orientation)
      end
    end

    # `a_ignore` is a step of its own, so a rotation keeps its order.
    for before_resize <- [true, false] do
      test "Cloudinary round-trips orientation 1 with a rotation, before_resize: #{before_resize}" do
        pipeline = %Pipeline{
          operations: [
            %Operations.Orientation{value: 1},
            %Operations.Resize{width: 400, height: 300, fit: :cover},
            %Operations.Rotate{angle: 90, before_resize: unquote(before_resize)}
          ]
        }

        assert {:ok, parsed} = parse_url(:cloudinary, pipeline)
        assert %Operations.Orientation{value: 1} = find_op(parsed, Operations.Orientation)

        assert %Operations.Rotate{angle: 90} = find_op(parsed, Operations.Rotate)
        assert rotation_after_resize?(parsed) == not unquote(before_resize)
      end
    end

    test "Cloudinary has no form for another orientation" do
      assert {:ok, parsed} =
               parse_url(:cloudinary, %Pipeline{operations: [%Operations.Orientation{value: 6}]})

      assert is_nil(find_op(parsed, Operations.Orientation))
    end

    for provider <- @providers do
      test "#{provider} round-trips a background colour" do
        pipeline = %Pipeline{operations: [%Operations.Background{color: "#ff0000"}]}

        assert {:ok, parsed} = parse_url(unquote(provider), pipeline)
        assert %Operations.Background{color: color} = find_op(parsed, Operations.Background)
        assert normalised_color(color) == "#ff0000"
      end
    end

    test "Cloudinary round-trips several effects and a trim, one to a component" do
      pipeline = %Pipeline{
        operations: [
          %Operations.Trim{mode: :border},
          %Operations.Resize{width: 300},
          %Operations.Adjust{brightness: 1.4, contrast: 1.5},
          %Operations.Blur{sigma: 2.0}
        ]
      }

      assert {:ok, parsed} = parse_url(:cloudinary, pipeline)

      assert [
               %Operations.Trim{mode: :border, threshold: 10},
               %Operations.Stage{},
               %Operations.Resize{width: 300},
               %Operations.Adjust{brightness: 1.4, contrast: 1.0},
               %Operations.Stage{},
               %Operations.Adjust{brightness: 1.0},
               %Operations.Stage{},
               %Operations.Blur{}
             ] = parsed.operations
    end

    for provider <- @providers do
      test "#{provider} round-trips a border trim" do
        pipeline = %Pipeline{operations: [%Operations.Trim{mode: :border}]}

        assert {:ok, parsed} = parse_url(unquote(provider), pipeline)
        assert %Operations.Trim{mode: :border, threshold: 10} = find_op(parsed, Operations.Trim)
      end
    end

    # Cloudinary's tolerance is in steps of 2.55, so it reaches the
    # threshold asked for or the next one above it.
    test "Cloudinary and ImageKit carry a trim threshold" do
      for threshold <- [1, 10, 25, 50, 99] do
        pipeline = %Pipeline{operations: [%Operations.Trim{mode: :border, threshold: threshold}]}

        assert {:ok, parsed} = parse_url(:imagekit, pipeline)
        assert %Operations.Trim{threshold: ^threshold} = find_op(parsed, Operations.Trim)

        assert {:ok, parsed} = parse_url(:cloudinary, pipeline)
        assert %Operations.Trim{threshold: written} = find_op(parsed, Operations.Trim)
        assert written >= threshold and written - threshold < 3
      end
    end

    test "Cloudinary and imgix carry a trim colour" do
      pipeline = %Pipeline{operations: [%Operations.Trim{mode: :border, color: [255, 0, 16]}]}

      for provider <- [:cloudinary, :imgix] do
        assert {:ok, parsed} = parse_url(provider, pipeline)
        assert %Operations.Trim{color: [255, 0, 16]} = find_op(parsed, Operations.Trim)
      end
    end

    test "Cloudflare carries an explicit trim" do
      trim = %Operations.Trim{mode: :explicit, top: 5, right: 0, bottom: 6, left: 7}

      assert {:ok, parsed} = parse_url(:cloudflare, %Pipeline{operations: [trim]})

      assert %Operations.Trim{mode: :explicit, top: 5, right: 0, bottom: 6, left: 7} =
               find_op(parsed, Operations.Trim)
    end
  end

  defp find_op(pipeline, module) do
    Enum.find(pipeline.operations, &match?(%{__struct__: ^module}, &1))
  end

  # Cloudinary reads `b_rgb:ff0000` and ImageKit `bg-FF0000`; either
  # way the colour is the same.
  defp normalised_color(color) do
    color
    |> String.replace_prefix("rgb:", "#")
    |> String.downcase()
  end

  defp project_and_parse(provider, gravity) do
    resize = %Operations.Resize{width: 300, height: 200, fit: :cover, gravity: gravity}
    pipeline = %Pipeline{operations: [resize]}

    with {:ok, parsed} <- parse_url(provider, pipeline) do
      parsed_resize = Enum.find(parsed.operations, &match?(%Operations.Resize{}, &1))
      {:ok, parsed_resize.gravity}
    end
  end

  defp parse_url(:cloudflare, pipeline) do
    parse_cloudflare(URL.cloudflare(pipeline, source_path: "/x.jpg"))
  end

  defp parse_url(:cloudinary, pipeline) do
    parse_cloudinary(URL.cloudinary(pipeline, source_path: "/x.jpg"))
  end

  defp parse_url(:imgix, pipeline) do
    parse_imgix(URL.imgix(pipeline, source_path: "/x.jpg"))
  end

  defp parse_url(:imagekit, pipeline) do
    parse_imagekit(URL.imagekit(pipeline, source_path: "/x.jpg"))
  end

  defp expected_gravity(provider, {:pixel, _x, _y}) when provider != :cloudinary do
    :center
  end

  defp expected_gravity(provider, {form, _x, _y})
       when form in [:crop_offset, :crop_center] and provider != :imagekit do
    :center
  end

  defp expected_gravity(provider, {form, _x, _y} = gravity) when form in [:xy, :focal] do
    if Map.get(@relative_gravity_providers, form) == provider do
      gravity
    else
      :center
    end
  end

  defp expected_gravity(:cloudflare, gravity) do
    Map.get(@cloudflare_corners, gravity, gravity)
  end

  defp expected_gravity(_provider, gravity) do
    gravity
  end

  # ── helpers ─────────────────────────────────────────────────────

  # Project URL → bare options string per provider, then parse.

  defp parse_cloudflare(url) do
    [_, opts, _] = Regex.run(~r{/cdn-cgi/image/([^/]+)/(.+)}, url)
    # image_plug's Cloudflare URL recogniser percent-decodes the path.
    CloudflareOptions.parse(URI.decode(opts))
  end

  defp parse_cloudinary(url) do
    # Every segment between `upload/` and the source is an options
    # stage; the source here never has a `/`.
    case Regex.run(~r{/[^/]+/image/upload/(.+)/([^/]+)$}, url) do
      [_, opts, _] -> CloudinaryOptions.parse(opts)
      # No options segment (default-only pipeline) — empty parse.
      nil -> CloudinaryOptions.parse("")
    end
  end

  defp parse_imgix(url) do
    case String.split(url, "?", parts: 2) do
      [_path, query] -> ImgixOptions.parse(query)
      [_path] -> ImgixOptions.parse("")
    end
  end

  defp parse_imagekit(url) do
    case Regex.run(~r{/[^/]+/tr:([^/]+)/(.+)}, url) do
      [_, opts, _] -> ImageKitOptions.parse(opts)
      nil -> ImageKitOptions.parse("")
    end
  end

  # Whether a parsed pipeline's rotation is in a stage after its resize's.
  defp rotation_after_resize?(pipeline) do
    resize = Enum.find_index(pipeline.operations, &match?(%Operations.Resize{}, &1))
    rotate = Enum.find_index(pipeline.operations, &match?(%Operations.Rotate{}, &1))

    pipeline.operations
    |> Enum.slice(resize..rotate//1)
    |> Enum.any?(&match?(%Operations.Stage{}, &1))
  end

  # Compare a parsed pipeline's Resize op against the original.
  # `drop_face_zoom` for providers (imgix) whose URL grammar can't
  # carry face_zoom — the parsed value will be the IR default.
  defp assert_resize_equiv(parsed_pipeline, original, options \\ []) do
    parsed = Enum.find(parsed_pipeline.operations, &match?(%Operations.Resize{}, &1))
    assert parsed, "expected a Resize in parsed ops, got: #{inspect(parsed_pipeline.operations)}"

    assert parsed.width == original.width
    assert parsed.height == original.height
    assert parsed.fit == original.fit
    assert parsed.gravity == original.gravity
    assert parsed.dpr == original.dpr

    unless Keyword.get(options, :drop_face_zoom, false) do
      assert parsed.face_zoom == original.face_zoom
    end

    if Operations.Resize.pad?(original) do
      assert pad_color(parsed.background) == pad_color(original.background)
    else
      assert is_nil(parsed.background)
    end
  end

  # A padding colour in one form, whichever way a provider spells it:
  # `:white`, `:transparent`, or six lowercase hex digits.
  defp pad_color(nil) do
    :white
  end

  defp pad_color(:transparent) do
    :transparent
  end

  defp pad_color(color) when is_binary(color) do
    digits =
      color
      |> String.trim_leading("#")
      |> String.downcase()

    cond do
      digits in ["white", "ffffff", "fff"] -> :white
      digits == "transparent" -> :transparent
      byte_size(digits) == 8 and String.ends_with?(digits, "00") -> :transparent
      true -> digits
    end
  end
end
