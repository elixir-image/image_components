defmodule Image.Components.URLTest do
  use ExUnit.Case, async: true

  alias Image.Components.URL
  alias Image.Plug.Pipeline
  alias Image.Plug.Pipeline.Operations
  alias Image.Plug.Signing

  doctest URL

  describe "default-trimming" do
    test "no resize op + nil output → Cloudflare emits format=auto fallback" do
      assert URL.cloudflare(%Pipeline{operations: [], output: nil}, source_path: "/x.jpg") ==
               "/cdn-cgi/image/format=auto/x.jpg"
    end

    test "Cloudflare default fit/gravity are skipped" do
      pipeline = %Pipeline{
        operations: [%Operations.Resize{width: 200, fit: :scale_down, gravity: :center}],
        output: nil
      }

      assert URL.cloudflare(pipeline, source_path: "/x.jpg") == "/cdn-cgi/image/width=200/x.jpg"
    end

    test "Cloudinary default fit (fit) and gravity (center) are skipped" do
      pipeline = %Pipeline{
        operations: [%Operations.Resize{width: 200, fit: :contain, gravity: :center}],
        output: nil
      }

      assert URL.cloudinary(pipeline, source_path: "/x.jpg") ==
               "/demo/image/upload/w_200/x.jpg"
    end

    test "imgix default fit (clip) is skipped" do
      pipeline = %Pipeline{
        operations: [%Operations.Resize{width: 200, fit: :contain}],
        output: nil
      }

      assert URL.imgix(pipeline, source_path: "/x.jpg") == "/x.jpg?w=200"
    end

    test "ImageKit default fit (maintain_ratio) and focus (center) are skipped" do
      pipeline = %Pipeline{
        operations: [%Operations.Resize{width: 200, fit: :contain, gravity: :center}],
        output: nil
      }

      assert URL.imagekit(pipeline, source_path: "/x.jpg") == "/demo/tr:w-200/x.jpg"
    end
  end

  describe "an :auto format" do
    test "is written as each provider's negotiation" do
      for {quality, cloudflare, cloudinary, imgix, imagekit} <- [
            {85, "format=auto", "f_auto", "auto=format%2Ccompress&q=85", "f-auto,q-85"},
            {60, "format=auto,quality=60", "f_auto,q_60", "auto=format%2Ccompress&q=60",
             "f-auto,q-60"}
          ] do
        pipeline = %Pipeline{
          operations: [%Operations.Resize{width: 200}],
          output: %Operations.Format{type: :auto, quality: quality}
        }

        options = [source_path: "/x.jpg"]

        assert URL.cloudflare(pipeline, options) ==
                 "/cdn-cgi/image/width=200,fit=contain,#{cloudflare}/x.jpg"

        assert URL.cloudinary(pipeline, options) == "/demo/image/upload/w_200,#{cloudinary}/x.jpg"
        assert URL.imgix(pipeline, options) == "/x.jpg?w=200&#{imgix}"
        assert URL.imagekit(pipeline, options) == "/demo/tr:w-200,#{imagekit}/x.jpg"
      end
    end

    test "is not written without an output" do
      pipeline = Image.Components.build_pipeline(%{width: 200})

      for provider <- [:cloudflare, :cloudinary, :imgix, :imagekit] do
        refute apply(URL, provider, [pipeline, [source_path: "/x.jpg"]]) =~ "auto"
      end
    end

    test "is what a quality with no format asks for" do
      pipeline = Image.Components.build_pipeline(%{width: 200, quality: 60})
      explicit = Image.Components.build_pipeline(%{width: 200, quality: 60, format: :auto})

      for provider <- [:cloudflare, :cloudinary, :imgix, :imagekit] do
        url = apply(URL, provider, [pipeline, [source_path: "/x.jpg"]])
        assert url =~ "auto"
        assert url == apply(URL, provider, [explicit, [source_path: "/x.jpg"]])
      end
    end
  end

  # The fit each provider writes, checked against the live CDNs and
  # Cloudflare's documentation. Each maps Cloudflare's meaning of the
  # fit: `:contain` may enlarge, `:scale_down` and `:crop` never do, and
  # `:cover`, `:pad` and `:squeeze` fill the box. `nil` means no fit
  # token, the provider's own default. A fit a provider lacks gets its
  # nearest: `c_lfill` and imgix `fit=min` never enlarge, Cloudinary
  # `c_fit` never stretches, and IIIF, which cannot crop or pad, fits
  # within the box.
  @fit_table %{
    cloudflare: %{
      contain: "fit=contain",
      scale_down: nil,
      cover: "fit=cover",
      crop: "fit=crop",
      pad: "fit=pad",
      squeeze: "fit=squeeze",
      aspect_crop: "fit=aspect-crop",
      extract: nil,
      outside: nil,
      scale_up: "fit=scale-up",
      pad_scale_down: "fit=pad",
      pad_unscaled: nil,
      pad_extract: "fit=pad",
      pad_extend: "fit=pad"
    },
    cloudinary: %{
      contain: "c_fit",
      scale_down: "c_limit",
      cover: "c_fill",
      crop: "c_lfill",
      pad: "c_pad",
      squeeze: "c_scale",
      aspect_crop: "c_lfill",
      extract: "c_crop",
      outside: "c_fit",
      scale_up: "c_mfit",
      pad_scale_down: "c_lpad",
      pad_unscaled: "c_mpad",
      pad_extract: "c_crop/w_300,h_300,c_mpad",
      pad_extend: "c_pad,b_white"
    },
    imgix: %{
      contain: nil,
      scale_down: "fit=max",
      cover: "fit=crop",
      crop: "fit=min",
      pad: "fit=fill",
      squeeze: "fit=scale",
      aspect_crop: "fit=min",
      extract: nil,
      outside: nil,
      scale_up: nil,
      pad_scale_down: "fit=fillmax",
      pad_unscaled: nil,
      pad_extract: "fit=fillmax",
      pad_extend: "fit=clamp"
    },
    imagekit: %{
      contain: "c-at_max_enlarge",
      scale_down: "c-at_max",
      cover: nil,
      crop: nil,
      pad: "cm-pad_resize",
      squeeze: "c-force",
      aspect_crop: nil,
      extract: "cm-extract",
      outside: "c-at_least",
      scale_up: "c-at_max_enlarge",
      pad_scale_down: "cm-pad_resize",
      pad_unscaled: "cm-pad_extract",
      pad_extract: "cm-pad_extract",
      pad_extend: "cm-pad_resize"
    },
    iiif: %{
      contain: "/^!300,300/",
      scale_down: "/!300,300/",
      cover: "/^!300,300/",
      crop: "/!300,300/",
      pad: "/!300,300/",
      squeeze: "/^300,300/",
      aspect_crop: "/!300,300/",
      extract: "/!300,300/",
      outside: "/^!300,300/",
      scale_up: "/^!300,300/",
      pad_scale_down: "/!300,300/",
      pad_unscaled: "/max/",
      pad_extract: "/max/",
      pad_extend: "/^!300,300/"
    }
  }

  @fit_tokens ~r/fit=|\bc_|\bcm?-|\/\^?!?\d+,\d*\//

  describe "fit" do
    for {provider, fits} <- @fit_table, {fit, token} <- fits, not is_nil(token) do
      test "#{provider} writes #{inspect(fit)} as #{token}" do
        resize = %Operations.Resize{width: 300, height: 300, fit: unquote(fit)}

        url =
          apply(URL, unquote(provider), [
            %Pipeline{operations: [resize], output: nil},
            [source_path: "/x.jpg"]
          ])

        assert url =~ unquote(token)
      end
    end

    for {provider, fits} <- @fit_table, {fit, nil} <- fits do
      test "#{provider} writes no fit for #{inspect(fit)}, its default" do
        resize = %Operations.Resize{width: 300, height: 300, fit: unquote(fit)}

        url =
          apply(URL, unquote(provider), [
            %Pipeline{operations: [resize], output: nil},
            [source_path: "/x.jpg"]
          ])

        refute url =~ @fit_tokens
      end
    end

    test "with one dimension, :contain is the default everywhere but Cloudflare" do
      resize = %Operations.Resize{width: 300, fit: :contain}
      pipeline = %Pipeline{operations: [resize], output: nil}

      assert URL.cloudflare(pipeline, source_path: "/x.jpg") ==
               "/cdn-cgi/image/width=300,fit=contain/x.jpg"

      assert URL.cloudinary(pipeline, source_path: "/x.jpg") == "/demo/image/upload/w_300/x.jpg"
      assert URL.imagekit(pipeline, source_path: "/x.jpg") =~ ~r{/tr:w-300[,/]}
      assert URL.iiif(pipeline, source_path: "/x.jpg") =~ "/^300,/"
    end

    test "Cloudinary places an extract by its top-left corner" do
      resize = %Operations.Resize{
        width: 300,
        height: 60,
        fit: :extract,
        gravity: {:crop_offset, 10, 20}
      }

      assert URL.cloudinary(%Pipeline{operations: [resize], output: nil}, source_path: "/x.jpg") ==
               "/demo/image/upload/w_300,h_60,c_crop,x_10,y_20/x.jpg"
    end

    test "IIIF never enlarges a :scale_down, :crop or :pad" do
      for fit <- [:scale_down, :crop, :pad] do
        resize = %Operations.Resize{width: 300, fit: fit}

        assert URL.iiif(%Pipeline{operations: [resize], output: nil}, source_path: "/x.jpg") =~
                 "/300,/"
      end
    end
  end

  describe "adjust ops — Cloudflare uses raw multipliers, others centred percentages" do
    setup do
      pipeline = %Pipeline{
        operations: [%Operations.Resize{width: 400}, %Operations.Adjust{contrast: 1.4}],
        output: nil
      }

      {:ok, pipeline: pipeline}
    end

    test "Cloudflare emits the raw multiplier", %{pipeline: pipeline} do
      assert URL.cloudflare(pipeline, source_path: "/x.jpg") =~ "contrast=1.4"
      refute URL.cloudflare(pipeline, source_path: "/x.jpg") =~ "contrast=40"
    end

    test "Cloudinary emits its own curve as e_contrast:N", %{pipeline: pipeline} do
      assert URL.cloudinary(pipeline, source_path: "/x.jpg") =~ "e_contrast:63"
    end

    test "imgix emits centred percentage as con=N", %{pipeline: pipeline} do
      assert URL.imgix(pipeline, source_path: "/x.jpg") =~ "con=40"
    end

    test "ImageKit URL grammar has no parameterised contrast — silently dropped",
         %{pipeline: pipeline} do
      url = URL.imagekit(pipeline, source_path: "/x.jpg")
      refute url =~ "contrast"
      refute url =~ "e-contrast"
    end
  end

  # The levels measured on each CDN to be as strong as `Image.blur/2` and
  # `Image.sharpen/2` by the same sigma.
  describe "contrast per provider" do
    test "is the multiplier on Cloudflare, a curve on Cloudinary and a percentage on imgix" do
      for {contrast, cloudflare, cloudinary, imgix} <- [
            {0.5, "0.5", -100, -50},
            {0.7, "0.7", -65, -30},
            {1.4, "1.4", 63, 40},
            {2.0, "2", 100, 100}
          ] do
        adjust = %Operations.Adjust{contrast: contrast}

        assert effect_url(:cloudflare, adjust) == "/cdn-cgi/image/contrast=#{cloudflare}/x.jpg"

        assert effect_url(:cloudinary, adjust) ==
                 "/demo/image/upload/e_contrast:#{cloudinary}/x.jpg"

        assert effect_url(:imgix, adjust) == "/x.jpg?con=#{imgix}"
      end
    end

    test "stays in Cloudinary's range and leaves out no change" do
      for {contrast, level} <- [{1.0e308, 100}, {3, 100}, {1.0e-308, -100}, {0, -100}] do
        assert effect_url(:cloudinary, %Operations.Adjust{contrast: contrast}) ==
                 "/demo/image/upload/e_contrast:#{level}/x.jpg"
      end

      assert effect_url(:cloudinary, %Operations.Adjust{contrast: 1}) ==
               "/demo/image/upload/x.jpg"
    end
  end

  describe "a format the provider does not have" do
    test "is left out of the URL" do
      for type <- [:gif, :tiff, :jp2, :pdf], quality <- [85, 50] do
        pipeline = %Pipeline{
          operations: [],
          output: %Operations.Format{type: type, quality: quality}
        }

        for provider <- [:cloudflare, :cloudinary, :imgix, :imagekit] do
          refute apply(URL, provider, [pipeline, [source_path: "/x"]]) =~ ~r/#{type}|f[-_=]|fm=/
        end
      end
    end

    test "is not one of Cloudflare's own" do
      for {type, format} <- [baseline_jpeg: "baseline-jpeg", json: "json", avif: "avif"] do
        pipeline = %Pipeline{operations: [], output: %Operations.Format{type: type}}

        assert URL.cloudflare(pipeline, source_path: "/x") == "/cdn-cgi/image/format=#{format}/x"
      end
    end
  end

  describe "adjustments stay in each provider's range" do
    test "Cloudinary's percentages" do
      for {field, value, level} <- [
            {:brightness, 0, -99},
            {:brightness, 0.01, -99},
            {:brightness, 0.02, -98},
            {:brightness, 2.5, 100},
            {:brightness, 10 ** 400, 100},
            {:saturation, 0.1, -90},
            {:saturation, 2.5, 100},
            {:gamma, 0.2, -50},
            {:gamma, 2.2, 120},
            {:gamma, 3, 150}
          ] do
        assert effect_url(:cloudinary, struct!(Operations.Adjust, [{field, value}])) ==
                 "/demo/image/upload/e_#{field}:#{level}/x.jpg"
      end
    end

    test "Cloudinary's grey, by how bright each channel looks" do
      for saturation <- [0, 0.0, -1] do
        assert effect_url(:cloudinary, %Operations.Adjust{saturation: saturation}) ==
                 "/demo/image/upload/e_grayscale/x.jpg"
      end
    end

    test "imgix's percentages" do
      for {field, value, query} <- [
            {:contrast, 0, "con=-100"},
            {:contrast, 2.5, "con=100"},
            {:saturation, 0, "sat=-100"},
            {:saturation, 1.0e308, "sat=100"}
          ] do
        assert effect_url(:imgix, struct!(Operations.Adjust, [{field, value}])) ==
                 "/x.jpg?#{query}"
      end
    end

    test "Cloudflare's multipliers, which have an effect at 0 only for saturation" do
      for {field, value, multiplier} <- [
            {:brightness, 0, "0.001"},
            {:brightness, 0.00001, "0.001"},
            {:contrast, 0.0, "0.001"},
            {:saturation, 0, "0"},
            {:gamma, 1.0e-308, "0.001"},
            {:brightness, 2.5, "2.5"},
            {:saturation, 10 ** 400, "255"}
          ] do
        assert effect_url(:cloudflare, struct!(Operations.Adjust, [{field, value}])) ==
                 "/cdn-cgi/image/#{field}=#{multiplier}/x.jpg"
      end
    end

    test "a gamma that is not above zero is left out" do
      for gamma <- [0, 0.0, -1] do
        adjust = %Operations.Adjust{gamma: gamma}
        assert effect_url(:cloudflare, adjust) == "/cdn-cgi/image/format=auto/x.jpg"
        assert effect_url(:cloudinary, adjust) == "/demo/image/upload/x.jpg"
      end
    end
  end

  # image_plug reads the strengths of these two providers as they are.
  describe "an adjustment read from a URL" do
    test "of imgix is a percentage on imgix and converted elsewhere" do
      for {field, strength, imgix, cloudflare, cloudinary} <- [
            {:brightness, 1.2, "bri=20", "brightness=1.4", "e_brightness:40"},
            {:brightness, 0.5, "bri=-50", "brightness=0.001", "e_brightness:-99"},
            {:contrast, 1.4, "con=40", "contrast=1.4", "e_contrast:63"},
            {:saturation, 1.125, "sat=12.5", "saturation=1.125", "e_saturation:13"},
            {:saturation, 0.0, "sat=-100", "saturation=0", "e_grayscale"},
            {:gamma, 1.49, "gam=49", "gamma=0.4977", "e_gamma:-50"},
            {:gamma, 0.83, "gam=-17", "gamma=1.3855", "e_gamma:39"},
            {:gamma, 0.0, "gam=-100", "gamma=255", "e_gamma:150"},
            {:gamma, -0.5, "gam=-150", "gamma=0.001", "e_gamma:-50"}
          ] do
        adjust = struct!(Operations.Adjust, [{:method, :display_p3}, {field, strength}])

        assert effect_url(:imgix, adjust) == "/x.jpg?#{imgix}"
        assert effect_url(:cloudflare, adjust) == "/cdn-cgi/image/#{cloudflare}/x.jpg"
        assert effect_url(:cloudinary, adjust) == "/demo/image/upload/#{cloudinary}/x.jpg"
      end
    end

    test "of Cloudinary is a percentage on Cloudinary and converted elsewhere" do
      for {field, strength, cloudinary, cloudflare, imgix} <- [
            {:brightness, 1.4, "e_brightness:40", "brightness=1.4", "bri=20"},
            {:brightness, 3.0, "e_brightness:200", "brightness=3", "bri=100"},
            {:contrast, 1.63, "e_contrast:63", "contrast=1.3969", "con=40"},
            {:contrast, 0.35, "e_contrast:-65", "contrast=0.703", "con=-30"},
            {:contrast, 0.0, "e_contrast:-100", "contrast=0.5", "con=-50"},
            {:saturation, 0.0, "e_saturation:-100", "saturation=0", "sat=-100"},
            {:gamma, 1.4, "e_gamma:40", "gamma=1.4", "gam=-17"}
          ] do
        adjust = struct!(Operations.Adjust, [{:method, :hsl}, {field, strength}])

        assert effect_url(:cloudinary, adjust) == "/demo/image/upload/#{cloudinary}/x.jpg"
        assert effect_url(:cloudflare, adjust) == "/cdn-cgi/image/#{cloudflare}/x.jpg"
        assert effect_url(:imgix, adjust) == "/x.jpg?#{imgix}"
      end
    end

    test "of Cloudinary has its effects in the order image_plug applies them" do
      adjust = %Operations.Adjust{
        method: :hsl,
        brightness: 1.1,
        contrast: 1.2,
        saturation: 1.3,
        gamma: 1.4
      }

      assert effect_url(:cloudinary, adjust) ==
               "/demo/image/upload/e_brightness:10/e_saturation:30/e_contrast:20/e_gamma:40/x.jpg"
    end

    test "is written whatever its strengths are" do
      for method <- [:display_p3, :hsl, :encoded, nil],
          strength <- [nil, "1", 1, 0, -1.0e308, 1.0e308, 1.0e-308, 10 ** 400],
          provider <- [:cloudflare, :cloudinary, :imgix, :imagekit, :iiif] do
        adjust = %Operations.Adjust{
          method: method,
          brightness: strength,
          contrast: strength,
          saturation: strength,
          gamma: strength
        }

        assert effect_url(provider, adjust) =~ "x"
      end
    end
  end

  describe "brightness per provider" do
    test "is the multiplier on Cloudflare, a percentage on Cloudinary and half of it on imgix" do
      for {brightness, cloudflare, cloudinary, imgix} <- [
            {0.5, "0.5", -50, -25},
            {1.4, "1.4", 40, 20},
            {2.0, "2", 100, 50}
          ] do
        adjust = %Operations.Adjust{brightness: brightness}

        assert effect_url(:cloudflare, adjust) ==
                 "/cdn-cgi/image/brightness=#{cloudflare}/x.jpg"

        assert effect_url(:cloudinary, adjust) ==
                 "/demo/image/upload/e_brightness:#{cloudinary}/x.jpg"

        assert effect_url(:imgix, adjust) == "/x.jpg?bri=#{imgix}"
        assert effect_url(:imagekit, adjust) == "/demo/x.jpg"
      end
    end

    test "stays in imgix's range and leaves out no change" do
      assert effect_url(:imgix, %Operations.Adjust{brightness: 1.0e308}) == "/x.jpg?bri=100"
      assert effect_url(:imgix, %Operations.Adjust{brightness: -1.0e308}) == "/x.jpg?bri=-100"
      assert effect_url(:imgix, %Operations.Adjust{brightness: 1}) == "/x.jpg"
    end
  end

  describe "gamma per provider" do
    test "is the multiplier on Cloudflare, a percentage on Cloudinary and reversed on imgix" do
      for {gamma, cloudflare, cloudinary, imgix} <- [
            {0.1, "0.1", -50, 100},
            {0.5, "0.5", -50, 49},
            {0.7, "0.7", -30, 23},
            {1.4, "1.4", 40, -17},
            {2.0, "2", 100, -33}
          ] do
        adjust = %Operations.Adjust{gamma: gamma}

        assert effect_url(:cloudflare, adjust) == "/cdn-cgi/image/gamma=#{cloudflare}/x.jpg"
        assert effect_url(:cloudinary, adjust) == "/demo/image/upload/e_gamma:#{cloudinary}/x.jpg"
        assert effect_url(:imgix, adjust) == "/x.jpg?gam=#{imgix}"
        assert effect_url(:imagekit, adjust) == "/demo/x.jpg"
      end
    end

    test "stays in imgix's range and leaves out what is no gamma" do
      assert effect_url(:imgix, %Operations.Adjust{gamma: 1.0e308}) == "/x.jpg?gam=-100"
      assert effect_url(:imgix, %Operations.Adjust{gamma: 1.0e-308}) == "/x.jpg?gam=100"

      for gamma <- [1, 1.0, 0, 0.0, -1.0] do
        assert effect_url(:imgix, %Operations.Adjust{gamma: gamma}) == "/x.jpg"
      end
    end
  end

  describe "blur / sharpen scaling per provider" do
    defp effect_url(provider, op) do
      apply(URL, provider, [%Pipeline{operations: [op], output: nil}, [source_path: "/x.jpg"]])
    end

    test "blur is each provider's level for the sigma, within its range" do
      for {sigma, cloudflare, cloudinary, imgix, imagekit} <- [
            {0.1, 1, 9, 1, 1},
            {1.0, 1, 85, 9, 1},
            {2.0, 3, 170, 17, 2},
            {5.0, 9, 425, 43, 5},
            {10.0, 19, 850, 85, 10},
            {85.0, 169, 2000, 723, 85},
            {1.0e308, 250, 2000, 2000, 100}
          ] do
        blur = %Operations.Blur{sigma: sigma}

        assert effect_url(:cloudflare, blur) == "/cdn-cgi/image/blur=#{cloudflare}/x.jpg"
        assert effect_url(:cloudinary, blur) == "/demo/image/upload/e_blur:#{cloudinary}/x.jpg"
        assert effect_url(:imgix, blur) == "/x.jpg?blur=#{imgix}"
        assert effect_url(:imagekit, blur) == "/demo/tr:bl-#{imagekit}/x.jpg"
      end
    end

    test "sharpen is each provider's level for the sigma, within its range" do
      for {sigma, cloudflare, cloudinary, imgix, imagekit} <- [
            {0.5, "0.5", 50, 10, "sharpen"},
            {0.75, "0.75", 75, 15, "sharpen-1"},
            {1.0, "1", 100, 20, "sharpen-1"},
            {1.1, "1.1", 110, 22, "sharpen-1"},
            {1.5, "1.5", 150, 30, "sharpen-2"},
            {5.0, "5", 500, 100, "sharpen-5"},
            {10.0, "10", 1000, 100, "sharpen-10"},
            {1.0e308, "10", 2000, 100, "sharpen-10"}
          ] do
        sharpen = %Operations.Sharpen{sigma: sigma}

        assert effect_url(:cloudflare, sharpen) == "/cdn-cgi/image/sharpen=#{cloudflare}/x.jpg"

        assert effect_url(:cloudinary, sharpen) ==
                 "/demo/image/upload/e_sharpen:#{cloudinary}/x.jpg"

        assert effect_url(:imgix, sharpen) == "/x.jpg?sharp=#{imgix}"
        assert effect_url(:imagekit, sharpen) == "/demo/tr:e-#{imagekit}/x.jpg"
      end
    end

    test "a whole Gaussian blur is written at its own sigma by the CDNs that blur by one" do
      blur = %Operations.Blur{sigma: 4.0, mask: :full}

      assert effect_url(:cloudflare, blur) == "/cdn-cgi/image/blur=8/x.jpg"
      assert effect_url(:cloudinary, blur) == "/demo/image/upload/e_blur:400/x.jpg"
      assert effect_url(:imgix, blur) == "/x.jpg?blur=40"
      assert effect_url(:imagekit, blur) == "/demo/tr:bl-5/x.jpg"
    end

    # The masks image_plug reads Cloudflare's `sharpen=2`, imgix's
    # `sharp=30`, Cloudinary's `e_sharpen` and ImageKit's `e-usm` as.
    test "an unsharp mask is written by its amount" do
      for {sharpen, cloudflare, cloudinary, imgix, imagekit} <- [
            {%{average: :box, amount: 2.0}, "2", ":200", 40, "sharpen-2"},
            {%{sigma: 1.7, amount: 0.6, light: :linear}, "1.5", ":150", 30, "sharpen-2"},
            {%{sigma: 1.7, amount: 4.0, light: :linear}, "10", ":1000", 200, "sharpen-10"},
            {%{sigma: 1.5, amount: 1.0, threshold: 0.025}, "1.5", "", 30, "usm-0-1.5-1-0.05"},
            {%{sigma: 2.0, amount: 0.8, radius: 1}, "0.8", ":80", 16, "usm-1-2-0.8-0"},
            {%{sigma: 1.0e308, amount: 1.0e308}, "10", ":2000", 100, "usm-0-1000-1000-0"}
          ] do
        sharpen = struct!(%Operations.Sharpen{method: :unsharp_mask}, sharpen)

        assert effect_url(:cloudflare, sharpen) == "/cdn-cgi/image/sharpen=#{cloudflare}/x.jpg"

        assert effect_url(:cloudinary, sharpen) ==
                 "/demo/image/upload/e_sharpen#{cloudinary}/x.jpg"

        assert effect_url(:imgix, sharpen) == "/x.jpg?sharp=#{imgix}"
        assert effect_url(:imagekit, sharpen) == "/demo/tr:e-#{imagekit}/x.jpg"
      end
    end

    test "a sigma or amount too large for a float is each provider's limit" do
      huge = 10 ** 400

      for blur <- [
            %Operations.Blur{sigma: huge},
            %Operations.Blur{sigma: huge, mask: :full},
            %Operations.Blur{sigma: huge, mask: :full, light: :linear, edges: :mirror}
          ] do
        assert effect_url(:cloudflare, blur) == "/cdn-cgi/image/blur=250/x.jpg"
        assert effect_url(:cloudinary, blur) == "/demo/image/upload/e_blur:2000/x.jpg"
        assert effect_url(:imgix, blur) == "/x.jpg?blur=2000"
        assert effect_url(:imagekit, blur) == "/demo/tr:bl-100/x.jpg"
      end

      for sharpen <- [
            %Operations.Sharpen{sigma: huge},
            %Operations.Sharpen{method: :unsharp_mask, average: :box, amount: huge},
            %Operations.Sharpen{method: :unsharp_mask, sigma: huge, amount: huge, radius: huge}
          ] do
        assert effect_url(:cloudflare, sharpen) == "/cdn-cgi/image/sharpen=10/x.jpg"
        assert effect_url(:cloudinary, sharpen) == "/demo/image/upload/e_sharpen:2000/x.jpg"
        assert effect_url(:imgix, sharpen) == "/x.jpg?sharp=100"

        assert effect_url(:imagekit, sharpen) =~
                 ~r"^/demo/tr:e-(sharpen-10|usm-4000-1000-1000-0)/"
      end
    end

    test "a sigma or amount of 0, or one that is not a number, writes nothing" do
      for op <- [
            %Operations.Blur{sigma: 0},
            %Operations.Blur{sigma: nil, mask: :full, light: :linear},
            %Operations.Sharpen{sigma: 0.0},
            %Operations.Sharpen{method: :unsharp_mask, sigma: 1.7, amount: 0.0, light: :linear},
            %Operations.Sharpen{method: :unsharp_mask, average: :box, amount: nil},
            %Operations.Sharpen{method: :unsharp_mask, sigma: 1.0e-300, amount: 1.0}
          ] do
        assert effect_url(:cloudflare, op) == "/cdn-cgi/image/format=auto/x.jpg"
        assert effect_url(:cloudinary, op) == "/demo/image/upload/x.jpg"
        assert effect_url(:imgix, op) == "/x.jpg"
        assert effect_url(:imagekit, op) == "/demo/x.jpg"
      end
    end
  end

  describe "face_zoom is expressible only in CDNs whose URL grammar supports it" do
    setup do
      pipeline = %Pipeline{
        operations: [%Operations.Resize{width: 400, fit: :cover, gravity: :face, face_zoom: 0.7}],
        output: nil
      }

      {:ok, pipeline: pipeline}
    end

    test "Cloudflare emits face-zoom=0.7", %{pipeline: pipeline} do
      assert URL.cloudflare(pipeline, source_path: "/x.jpg") =~ "face-zoom=0.7"
    end

    test "Cloudinary emits z_0.7", %{pipeline: pipeline} do
      assert URL.cloudinary(pipeline, source_path: "/x.jpg") =~ "z_0.7"
    end

    test "ImageKit emits z-0.7", %{pipeline: pipeline} do
      assert URL.imagekit(pipeline, source_path: "/x.jpg") =~ "z-0.7"
    end

    test "imgix has no face-zoom parameter — silently dropped", %{pipeline: pipeline} do
      url = URL.imgix(pipeline, source_path: "/x.jpg")
      refute url =~ "facepad"
      refute url =~ "face-zoom"
    end

    test "Cloudinary drops z_ when gravity is not :face — regression: bare z_ caused source_not_found" do
      pipeline = %Pipeline{
        operations: [%Operations.Resize{width: 400, fit: :cover, gravity: :auto, face_zoom: 0.7}],
        output: nil
      }

      refute URL.cloudinary(pipeline, source_path: "/x.jpg") =~ "z_"
    end
  end

  describe "vignette is expressible only in Cloudinary's URL grammar" do
    setup do
      pipeline = %Pipeline{operations: [%Operations.Vignette{strength: 0.6}], output: nil}
      {:ok, pipeline: pipeline}
    end

    test "Cloudinary emits e_vignette:60", %{pipeline: pipeline} do
      assert URL.cloudinary(pipeline, source_path: "/x.jpg") =~ "e_vignette:60"
    end

    test "Cloudinary writes a strength of 0, which has a sharp edge" do
      for strength <- [0, 0.0] do
        pipeline = %Pipeline{operations: [%Operations.Vignette{strength: strength}], output: nil}

        assert URL.cloudinary(pipeline, source_path: "/x.jpg") ==
                 "/demo/image/upload/e_vignette:0/x.jpg"
      end
    end

    test "Cloudinary leaves out a strength below 0 or not a number" do
      for strength <- [-0.5, nil, "0.5"] do
        pipeline = %Pipeline{operations: [%Operations.Vignette{strength: strength}], output: nil}

        assert URL.cloudinary(pipeline, source_path: "/x.jpg") ==
                 "/demo/image/upload/x.jpg"
      end
    end

    test "Cloudflare drops vignette", %{pipeline: pipeline} do
      refute URL.cloudflare(pipeline, source_path: "/x.jpg") =~ "vignette"
    end

    test "imgix drops vignette", %{pipeline: pipeline} do
      refute URL.imgix(pipeline, source_path: "/x.jpg") =~ "vignette"
    end

    test "ImageKit drops vignette", %{pipeline: pipeline} do
      refute URL.imagekit(pipeline, source_path: "/x.jpg") =~ "vignette"
    end
  end

  describe "an imgix tint" do
    test "has its strength as the alpha of the colour" do
      for {strength, query} <- [
            {1.0, "monochrome=ff8000"},
            {128 / 255, "monochrome=80ff8000"},
            {0.2, "monochrome=33ff8000"},
            {2, "monochrome=ff8000"},
            {"1", "monochrome=ff8000"},
            {0, ""},
            {-1, ""}
          ] do
        tint = %Operations.Tint{color: [255, 128, 0], strength: strength}
        assert effect_url(:imgix, tint) == String.trim_trailing("/x.jpg?#{query}", "?")
      end
    end

    test "is left out when its colour is not three channels" do
      for color <- [[256, 0, 0], [1.5, 0, 0], [0, 0], nil, "red"] do
        assert effect_url(:imgix, %Operations.Tint{color: color}) == "/x.jpg"
      end
    end

    test "is taken from the adjustment that holds it" do
      tint = %Operations.Tint{color: [255, 128, 0], method: :display_p3, strength: 0.2}
      adjust = %Operations.Adjust{method: :display_p3, brightness: 1.2, tint: tint}

      assert effect_url(:imgix, adjust) == "/x.jpg?bri=20&monochrome=33ff8000"
    end
  end

  describe "tint is expressible only as imgix monochrome" do
    setup do
      pipeline = %Pipeline{operations: [%Operations.Tint{color: [128, 80, 200]}], output: nil}
      {:ok, pipeline: pipeline}
    end

    test "imgix emits monochrome=8050c8", %{pipeline: pipeline} do
      url = URL.imgix(pipeline, source_path: "/x.jpg")
      assert url =~ "monochrome=8050c8"
    end

    test "Cloudflare drops tint", %{pipeline: pipeline} do
      refute URL.cloudflare(pipeline, source_path: "/x.jpg") =~ "monochrome"
      refute URL.cloudflare(pipeline, source_path: "/x.jpg") =~ "tint"
    end

    test "Cloudinary drops tint", %{pipeline: pipeline} do
      refute URL.cloudinary(pipeline, source_path: "/x.jpg") =~ "monochrome"
    end

    test "ImageKit drops tint", %{pipeline: pipeline} do
      refute URL.imagekit(pipeline, source_path: "/x.jpg") =~ "monochrome"
    end
  end

  describe ":host is prepended verbatim" do
    test "Cloudflare with /img mount prefix" do
      pipeline = %Pipeline{operations: [%Operations.Resize{width: 200}], output: nil}

      assert URL.cloudflare(pipeline, source_path: "/x.jpg", host: "/img") ==
               "/img/cdn-cgi/image/width=200,fit=contain/x.jpg"
    end

    test "imgix accepts an absolute host" do
      pipeline = %Pipeline{operations: [%Operations.Resize{width: 200}], output: nil}

      assert URL.imgix(pipeline, source_path: "/x.jpg", host: "https://my.imgix.net") ==
               "https://my.imgix.net/x.jpg?w=200"
    end
  end

  describe "Cloudinary :cloudinary_account / ImageKit :imagekit_endpoint overrides" do
    test "Cloudinary uses :cloudinary_account when supplied" do
      pipeline = %Pipeline{operations: [], output: nil}

      assert URL.cloudinary(pipeline, source_path: "/x.jpg", cloudinary_account: "my-cloud") ==
               "/my-cloud/image/upload/x.jpg"
    end

    test "ImageKit uses :imagekit_endpoint when supplied" do
      pipeline = %Pipeline{operations: [], output: nil}

      assert URL.imagekit(pipeline, source_path: "/x.jpg", imagekit_endpoint: "my-account") ==
               "/my-account/x.jpg"
    end
  end

  describe ":source_path" do
    @resize %Pipeline{operations: [%Operations.Resize{width: 200}], output: nil}

    defp source_urls(source, options \\ []) do
      options = [source_path: source] ++ options

      %{
        cloudflare: URL.cloudflare(@resize, options),
        cloudinary: URL.cloudinary(@resize, options),
        imgix: URL.imgix(@resize, options),
        imagekit: URL.imagekit(@resize, options),
        iiif: URL.iiif(@resize, options)
      }
    end

    defp expected_urls(path, identifier) do
      %{
        cloudflare: "/cdn-cgi/image/width=200,fit=contain/#{path}",
        cloudinary: "/demo/image/upload/w_200/#{path}",
        imgix: "/#{path}?w=200",
        imagekit: "/demo/tr:w-200/#{path}",
        iiif: "/iiif/3/#{identifier}/full/^200,/0/default.jpg"
      }
    end

    test "a query on the source stays the URL's query" do
      assert source_urls("/cat.jpg?vsn=d") == %{
               cloudflare: "/cdn-cgi/image/width=200,fit=contain/cat.jpg?vsn=d",
               cloudinary: "/demo/image/upload/w_200/cat.jpg?vsn=d",
               imgix: "/cat.jpg?vsn=d&w=200",
               imagekit: "/demo/tr:w-200/cat.jpg?vsn=d",
               iiif: "/iiif/3/cat.jpg/full/^200,/0/default.jpg?vsn=d"
             }

      assert URL.iiif_info_url(source_path: "/cat.jpg?vsn=d") == "/iiif/3/cat.jpg/info.json"
    end

    test "an empty query is dropped" do
      assert source_urls("/cat.jpg?") == expected_urls("cat.jpg", "cat.jpg")
    end

    test "the transform wins over the source's own imgix parameter" do
      assert URL.imgix(@resize, source_path: "/cat.jpg?w=50&vsn=d&%77=9") ==
               "/cat.jpg?vsn=d&w=200"

      empty = %Pipeline{operations: [], output: nil}
      assert URL.imgix(empty, source_path: "/cat.jpg?w=50") == "/cat.jpg?w=50"
    end

    test "characters a URL cannot hold are percent-encoded" do
      for {source, path, identifier} <- [
            {"/my cat.png", "my%20cat.png", "my%20cat.png"},
            {"/ü.png", "%C3%BC.png", "%C3%BC.png"},
            {"/cat#1.png", "cat%231.png", "cat%231.png"},
            {"/100%.png", "100%25.png", "100%25.png"},
            {"/a,b.png", "a%2Cb.png", "a%2Cb.png"},
            {"/a\"<b>\\.png", "a%22%3Cb%3E%5C.png", "a%22%3Cb%3E%5C.png"},
            {"/a/b.png", "a/b.png", "a%2Fb.png"},
            {<<"/", 255, ".png">>, "%FF.png", "%FF.png"}
          ] do
        assert source_urls(source) == expected_urls(path, identifier)
      end
    end

    test "an escape the source already has is not escaped again" do
      assert source_urls("/my%20cat.png") == expected_urls("my%20cat.png", "my%20cat.png")
      assert source_urls("/a%3Fb.png") == expected_urls("a%3Fb.png", "a%3Fb.png")
    end

    test "a source with no leading slash never joins the host" do
      host = "https://my-source.imgix.net"

      for {source, path} <- [
            {"cat.jpg", "cat.jpg"},
            {"@evil.example/x.jpg", "@evil.example/x.jpg"}
          ] do
        assert URL.imgix(@resize, source_path: source, host: host) == "#{host}/#{path}?w=200"
      end
    end

    test "an absolute source is one escaped segment on imgix and IIIF" do
      source = "http://avatars.com/john smith.png?v=1"
      escaped = "http%3A%2F%2Favatars.com%2Fjohn%2520smith.png%3Fv%3D1"
      urls = source_urls(source)

      assert urls.imgix == "/#{escaped}?w=200"
      assert urls.iiif == "/iiif/3/#{escaped}/full/^200,/0/default.jpg"

      assert urls.cloudflare ==
               "/cdn-cgi/image/width=200,fit=contain/http://avatars.com/john%20smith.png?v=1"

      assert urls.imagekit == "/demo/tr:w-200/http://avatars.com/john%20smith.png?v=1"
    end

    test "the prefix matches whether or not either side is escaped" do
      for source <- ["/my files/cat.jpg?vsn=d", "/my%20files/cat.jpg?vsn=d"],
          prefix <- ["/my files", "/my%20files/"] do
        assert URL.imgix(@resize, source_path: source, source_prefix: prefix) ==
                 "/cat.jpg?vsn=d&w=200"
      end
    end

    test "a source that is not a string does not raise" do
      for source <- [nil, :cat, 42, %{}, {:a, :b}, ["/cat.jpg"]] do
        assert source_urls(source) == expected_urls("", "")
      end
    end

    test "a signed URL is signed as it is written" do
      for source <- ["/my cat.png", "/ü.png?vsn=d", "/cat.jpg?vsn=d"] do
        urls = source_urls(source, sign: ["k"])

        assert Signing.verify(urls.cloudflare, ["k"], required?: true) == :ok
        assert Signing.verify(urls.iiif, ["k"], required?: true) == :ok
        refute String.match?(urls.imgix, ~r/[^\x21-\x7e]/)
      end

      unsigned = URL.cloudinary(@resize, source_path: "/cat.jpg", sign: ["k"])

      assert URL.cloudinary(@resize, source_path: "/cat.jpg?vsn=d", sign: ["k"]) ==
               unsigned <> "?vsn=d"
    end
  end

  describe ":source_prefix" do
    @resize %Pipeline{operations: [%Operations.Resize{width: 200}], output: nil}
    @source "/uploads/site-1/media/cat.jpg"

    test "is removed from the source in every builder" do
      options = [source_path: @source, source_prefix: "/uploads"]

      assert URL.cloudflare(@resize, options) ==
               "/cdn-cgi/image/width=200,fit=contain/site-1/media/cat.jpg"

      assert URL.cloudinary(@resize, options) == "/demo/image/upload/w_200/site-1/media/cat.jpg"
      assert URL.imgix(@resize, options) == "/site-1/media/cat.jpg?w=200"
      assert URL.imagekit(@resize, options) == "/demo/tr:w-200/site-1/media/cat.jpg"

      assert URL.iiif(@resize, options) ==
               "/iiif/3/site-1%2Fmedia%2Fcat.jpg/full/^200,/0/default.jpg"

      assert URL.iiif_info_url(options) == "/iiif/3/site-1%2Fmedia%2Fcat.jpg/info.json"
    end

    test "leading and trailing slashes are not significant" do
      for prefix <- ["/uploads", "uploads", "/uploads/", "uploads/", "//uploads//"] do
        assert URL.imgix(@resize, source_path: @source, source_prefix: prefix) ==
                 "/site-1/media/cat.jpg?w=200"
      end

      assert URL.imgix(@resize, source_path: "uploads/cat.jpg", source_prefix: "/uploads") ==
               "/cat.jpg?w=200"
    end

    test "strips several segments" do
      assert URL.imgix(@resize, source_path: @source, source_prefix: "/uploads/site-1") ==
               "/media/cat.jpg?w=200"
    end

    test "matches whole segments only" do
      for source <- ["/uploads-old/cat.jpg", "/uploadscat.jpg", "/other/uploads/cat.jpg"] do
        assert URL.imgix(@resize, source_path: source, source_prefix: "/uploads") ==
                 "#{source}?w=200"
      end
    end

    test "leaves a source that is only the prefix as given" do
      for source <- ["/uploads", "/uploads/"] do
        assert URL.imgix(@resize, source_path: source, source_prefix: "/uploads") ==
                 "#{source}?w=200"
      end
    end

    test "a part of the URL that is not text is its default" do
      for value <- [nil, %{}, {1, 2}, [1 | 2], <<255>>, 1.5, true] do
        options = [
          source_path: "/x.jpg",
          host: value,
          cloudinary_account: value,
          imagekit_endpoint: value,
          iiif_prefix: value
        ]

        assert URL.cloudflare(@resize, options) =~ ~r{\A/cdn-cgi/image/.*/x\.jpg\z}
        assert URL.cloudinary(@resize, options) =~ ~r{\A/demo/image/upload/.*/x\.jpg\z}
        assert URL.imgix(@resize, options) =~ ~r{\A/x\.jpg\?}
        assert URL.imagekit(@resize, options) =~ ~r{\A/demo/tr:.*/x\.jpg\z}
        assert URL.iiif(@resize, options) =~ ~r{\A/iiif/3/x\.jpg/full/}
        assert URL.iiif_info_url(options) == "/iiif/3/x.jpg/info.json"
      end
    end

    test "a host may be a URI, and an account an atom or an integer" do
      host = URI.parse("https://img.example.com:8443/base")
      options = [source_path: "/x.jpg", host: host]

      for {account, segment} <- [{:shop, "shop"}, {42, "42"}] do
        assert URL.cloudinary(@resize, [cloudinary_account: account] ++ options) =~
                 "https://img.example.com:8443/base/#{segment}/image/upload/"
      end
    end

    test "an adjustment, zoom or vignette too large for a float does not raise" do
      for value <- [1.0e308, -1.0e308, 10 ** 400, -(10 ** 400)],
          provider <- [:cloudflare, :cloudinary, :imgix, :imagekit, :iiif],
          op <- [
            %Operations.Adjust{
              brightness: value,
              contrast: value,
              saturation: value,
              gamma: value
            },
            %Operations.Resize{
              width: 100,
              height: 100,
              gravity: :face,
              fit: :cover,
              face_zoom: value
            },
            %Operations.Vignette{strength: value}
          ] do
        pipeline = %Pipeline{operations: [op], output: nil}
        assert provider |> then(&apply(URL, &1, [pipeline, []])) |> is_binary()
      end
    end

    test "an empty or invalid prefix leaves the source as given" do
      for prefix <- [nil, "", "/", "//", :uploads, :"", 42, ["/uploads"]] do
        assert URL.imgix(@resize, source_path: @source, source_prefix: prefix) ==
                 "#{@source}?w=200"
      end
    end

    test "the signature covers the stripped URL" do
      url =
        URL.cloudflare(@resize,
          source_path: @source,
          source_prefix: "/uploads",
          host: "/img",
          sign: ["k"]
        )

      assert String.starts_with?(
               url,
               "/img/cdn-cgi/image/width=200,fit=contain/site-1/media/cat.jpg?sig="
             )

      assert Signing.verify(url, ["k"], required?: true) == :ok
    end
  end

  describe "a rotation by part of a degree" do
    test "is written in whole degrees on Cloudinary, whose `.` separates turns" do
      for {angle, options} <- [
            {22.5, "a_23/"},
            {22.4, "a_22/"},
            {-22.5, "a_338/"},
            {45.0, "a_45/"},
            {382.5, "a_23/"},
            {0.4, ""},
            {359.7, ""},
            {-0.2, ""}
          ] do
        pipeline = %Pipeline{operations: [%Operations.Rotate{angle: angle}], output: nil}

        assert URL.cloudinary(pipeline, source_path: "/x.jpg") ==
                 "/demo/image/upload/#{options}x.jpg"
      end
    end

    test "after the resize has a stage of its own only when it turns" do
      for {angle, options} <- [{22.5, "w_300/a_23"}, {0.4, "w_300"}] do
        ops = [%Operations.Resize{width: 300}, %Operations.Rotate{angle: angle}]

        assert URL.cloudinary(%Pipeline{operations: ops, output: nil}, source_path: "/x.jpg") ==
                 "/demo/image/upload/#{options}/x.jpg"
      end
    end

    test "is written as it is on the others" do
      pipeline = %Pipeline{operations: [%Operations.Rotate{angle: 22.5}], output: nil}

      assert URL.imgix(pipeline, source_path: "/x.jpg") == "/x.jpg?rot=337.5"
      assert URL.imagekit(pipeline, source_path: "/x.jpg") == "/demo/tr:rt-22.5/x.jpg"

      assert URL.iiif(pipeline, source_path: "/x.jpg") ==
               "/iiif/3/x.jpg/full/max/22.5/default.jpg"
    end
  end

  describe "a rotation after the resize" do
    setup do
      resize = %Operations.Resize{width: 400, height: 300, fit: :cover, gravity: :west}

      %{
        after: %Pipeline{operations: [resize, %Operations.Rotate{angle: 90}], output: nil},
        before: %Pipeline{
          operations: [resize, %Operations.Rotate{angle: 90, before_resize: true}],
          output: nil
        }
      }
    end

    test "is a later stage on Cloudinary and ImageKit", %{
      after: after_resize,
      before: before_resize
    } do
      assert URL.cloudinary(after_resize, source_path: "/x.jpg") =~
               "/w_400,h_300,c_fill,g_west/a_90/"

      assert URL.cloudinary(before_resize, source_path: "/x.jpg") =~
               "/w_400,h_300,c_fill,g_west,a_90/"

      assert URL.imagekit(after_resize, source_path: "/x.jpg") =~
               "/tr:w-400,h-300,fo-left:rt-90/"

      assert URL.imagekit(before_resize, source_path: "/x.jpg") =~
               "/tr:w-400,h-300,fo-left,rt-90/"
    end

    test "turns the box and gravity on Cloudflare", %{after: after_resize, before: before_resize} do
      assert URL.cloudflare(after_resize, source_path: "/x.jpg") =~
               "width=300,height=400,fit=cover,gravity=top,rotate=90"

      assert URL.cloudflare(before_resize, source_path: "/x.jpg") =~
               "width=400,height=300,fit=cover,gravity=left,rotate=90"
    end

    test "needs no later stage without a resize" do
      pipeline = %Pipeline{operations: [%Operations.Rotate{angle: 30}], output: nil}

      assert URL.cloudinary(pipeline, source_path: "/x.jpg") =~ "/upload/a_30/x.jpg"
      assert URL.imagekit(pipeline, source_path: "/x.jpg") =~ "/tr:rt-30/x.jpg"
    end
  end

  describe "a side relative to the image" do
    test "is a fraction on the providers that have one and a percentage on IIIF" do
      for {sides, cloudinary, imgix, imagekit, iiif} <- [
            {[width: 0.5], "w_0.5,c_fill", "w=0.5&fit=crop", "w-0.5", "^pct:50"},
            {[height: 0.5], "h_0.5,c_fill", "h=0.5&fit=crop", "h-0.5", "^pct:50"},
            {[width: 0.5, height: 0.25], "w_0.5,h_0.25,c_fill", "w=0.5&h=0.25&fit=crop",
             "w-0.5,h-0.25", "^pct:25"},
            {[width: 1, height: 0.5], "w_1.0,h_0.5,c_fill", "w=1.0&h=0.5&fit=crop",
             "w-0.99999,h-0.5", "^pct:50"},
            {[width: 1.5], "w_1.5,c_fill", "w=1.0&fit=crop", "w-0.99999", "^pct:150"}
          ] do
        resize = relative_resize(sides, fit: :cover)

        assert effect_url(:cloudinary, resize) == "/demo/image/upload/#{cloudinary}/x.jpg"
        assert effect_url(:imgix, resize) == "/x.jpg?#{imgix}"
        assert effect_url(:imagekit, resize) == "/demo/tr:#{imagekit}/x.jpg"
        assert effect_url(:iiif, resize) == "/iiif/3/x.jpg/full/#{iiif}/0/default.jpg"
        assert effect_url(:cloudflare, resize) == "/cdn-cgi/image/fit=cover/x.jpg"
      end
    end

    test "is left out beside one in pixels where the provider cannot mix them" do
      resize = %Operations.Resize{width: {:relative, 0.5, :nearest}, height: 200, fit: :cover}

      assert effect_url(:cloudinary, resize) == "/demo/image/upload/h_200,c_fill/x.jpg"
      assert effect_url(:cloudflare, resize) == "/cdn-cgi/image/height=200,fit=cover/x.jpg"
      assert effect_url(:iiif, resize) == "/iiif/3/x.jpg/full/^,200/0/default.jpg"
      assert effect_url(:imgix, resize) == "/x.jpg?w=0.5&h=200&fit=crop"
      assert effect_url(:imagekit, resize) == "/demo/tr:w-0.5,h-200/x.jpg"
    end

    test "that enlarges is the whole image on IIIF where the fit does not" do
      resize = relative_resize([width: 0.8], fit: :scale_down, dpr: 2)
      assert effect_url(:iiif, resize) == "/iiif/3/x.jpg/full/pct:100/0/default.jpg"
    end

    test "and a ratio to it is ImageKit's ar, and left out elsewhere" do
      for {width, height, imagekit} <- [
            {{:relative, 0.5, :nearest}, {:ratio, 9 / 16}, "w-0.5,ar-16-9"},
            {{:ratio, 16 / 9}, {:relative, 0.5, :nearest}, "h-0.5,ar-16-9"},
            {{:relative, 0.5, :nearest}, {:ratio, 1}, "w-0.5,ar-1-1"}
          ] do
        resize = %Operations.Resize{width: width, height: height, fit: :cover}

        assert effect_url(:imagekit, resize) == "/demo/tr:#{imagekit}/x.jpg"
        assert effect_url(:cloudinary, resize) =~ ~r"/[wh]_0.5,c_fill/"
        assert effect_url(:imgix, resize) =~ ~r"\?[wh]=0.5&fit=crop$"
      end
    end

    test "has a relative place for a crop on Cloudinary, and one in pixels says nothing" do
      for {fit, gravity, options} <- [
            {:cover, {:focal, 0.1, 0.25}, "c_fill,g_xy_center,x_0.1,y_0.25"},
            {:cover, {:pixel, 10, 20}, "c_fill"},
            {:extract, {:crop_offset, {:relative, 0.1}, 0}, "c_crop,x_0.1,y_0"},
            {:extract, {:crop_offset, 10, 20}, "c_crop"},
            {:scale_down, {:focal, 0.1, 0.25}, "c_limit"}
          ] do
        resize = relative_resize([width: 0.5, height: 0.5], fit: fit, gravity: gravity)

        assert effect_url(:cloudinary, resize) ==
                 "/demo/image/upload/w_0.5,h_0.5,#{options}/x.jpg"
      end

      for {fit, gravity, options} <- [
            {:cover, {:focal, 0.1, 0.25}, "c_fill"},
            {:extract, {:crop_offset, {:relative, 0.1}, 0}, "c_crop"}
          ] do
        resize = %Operations.Resize{width: 300, height: 200, fit: fit, gravity: gravity}

        assert effect_url(:cloudinary, resize) ==
                 "/demo/image/upload/w_300,h_200,#{options}/x.jpg"
      end
    end

    test "is cut and then padded by Cloudinary's :pad_extract" do
      resize = relative_resize([width: 0.5, height: 1.5], fit: :pad_extract)

      assert effect_url(:cloudinary, resize) ==
               "/demo/image/upload/w_0.5,h_1.0,c_crop/w_1.0,h_1.5,c_mpad,b_white/x.jpg"
    end

    test "in pixels with a fraction is whole on Cloudinary, which reads a point as a fraction" do
      resize = %Operations.Resize{width: 300.5, height: 0.4}
      assert effect_url(:cloudinary, resize) == "/demo/image/upload/w_301,h_1,c_fit/x.jpg"
    end

    test "never raises" do
      sides = [
        nil,
        300,
        300.5,
        :auto,
        {:ratio, 1.5},
        {:ratio, 0},
        {:ratio, nil},
        {:relative, 0.5, :down},
        {:relative, 0, :nearest},
        {:relative, 1.0e-300, :nearest},
        {:relative, 1.0e300, :nearest},
        {:relative, nil, :nearest}
      ]

      gravities = [
        :north,
        {:focal, 2, -1},
        {:focal, nil, 0.5},
        {:pixel, 1, 2},
        {:crop_offset, {:relative, 1.0e300}, 5}
      ]

      for width <- sides,
          height <- sides,
          fit <- [:contain, :cover, :extract, :pad, :pad_extract],
          gravity <- gravities,
          provider <- [:cloudflare, :cloudinary, :imgix, :imagekit, :iiif] do
        resize = %Operations.Resize{
          width: width,
          height: height,
          fit: fit,
          gravity: gravity,
          dpr: 2,
          x_position: {:start, {:relative, 1.0e300}},
          y_position: {:center, nil}
        }

        assert effect_url(provider, resize) =~ "x"
      end
    end

    defp relative_resize(sides, options) do
      relative = for {side, fraction} <- sides, do: {side, {:relative, fraction, :nearest}}
      struct!(Operations.Resize, relative ++ options)
    end
  end

  describe "the offset of a padded image" do
    test "is Cloudinary's x and y, and no other provider has one" do
      for {fit, mode} <- [pad: "pad", pad_scale_down: "lpad", pad_unscaled: "mpad"] do
        resize = %Operations.Resize{
          width: 300,
          height: 200,
          fit: fit,
          gravity: :north,
          x_position: {:center_up, -15},
          y_position: {:start, 20}
        }

        assert effect_url(:cloudinary, resize) ==
                 "/demo/image/upload/w_300,h_200,c_#{mode},g_north,x_-15,y_20,b_white/x.jpg"

        for provider <- [:cloudflare, :imgix, :imagekit, :iiif] do
          assert effect_url(provider, resize) ==
                   effect_url(provider, %{
                     resize
                     | x_position: {:center, 0},
                       y_position: {:start, 0}
                   })
        end
      end
    end

    test "is left out when it is none, or of another kind than the sides" do
      for {width, x_position, options} <- [
            {300, {:center_up, 0}, "w_300,c_pad"},
            {300, {:center_up, {:relative, 0.1}}, "w_300,c_pad"},
            {{:relative, 0.5, :down}, {:center_up, {:relative, -0.1}}, "w_0.5,c_pad,x_-0.1"},
            {{:relative, 0.5, :down}, {:center_up, {:relative, 0.0}}, "w_0.5,c_pad"},
            {{:relative, 0.5, :down}, {:center_up, 10}, "w_0.5,c_pad"}
          ] do
        resize = %Operations.Resize{width: width, fit: :pad, x_position: x_position}

        assert effect_url(:cloudinary, resize) ==
                 "/demo/image/upload/#{options},b_white/x.jpg"
      end
    end
  end

  describe "orientation" do
    test "is a_ignore on Cloudinary only for orientation 1" do
      ignore = %Pipeline{
        operations: [%Operations.Orientation{value: 1}, %Operations.Resize{width: 400}]
      }

      other = %Pipeline{
        operations: [%Operations.Orientation{value: 6}, %Operations.Resize{width: 400}]
      }

      assert URL.cloudinary(ignore, source_path: "/x.jpg") =~ "/upload/a_ignore/w_400"
      refute URL.cloudinary(other, source_path: "/x.jpg") =~ "a_ignore"
    end

    test "is orient on imgix and dropped elsewhere" do
      pipeline = %Pipeline{operations: [%Operations.Orientation{value: 6}]}

      assert URL.imgix(pipeline, source_path: "/x.jpg") =~ "orient=6"
      refute URL.cloudflare(pipeline, source_path: "/x.jpg") =~ "orient"
      refute URL.imagekit(pipeline, source_path: "/x.jpg") =~ "orient"
      assert URL.iiif(pipeline, source_path: "/x.jpg") =~ "/full/max/0/"
    end
  end

  describe "padding colour" do
    defp pad(background, ops \\ []) do
      %Pipeline{
        operations: [
          %Operations.Resize{width: 400, height: 400, fit: :pad, background: background} | ops
        ],
        output: nil
      }
    end

    test "is white by default, written where a provider would not pad in white" do
      assert URL.imgix(pad(nil), source_path: "/x.jpg") =~ "fill=solid&fill-color=FFFFFF"
      assert URL.cloudinary(pad(nil), source_path: "/x.jpg") =~ "c_pad,b_white/"
      refute URL.cloudflare(pad(nil), source_path: "/x.jpg") =~ "background"
      refute URL.imagekit(pad(nil), source_path: "/x.jpg") =~ "bg-"
    end

    test "is each provider's form of a colour with alpha" do
      pipeline = pad("#ff000080")

      assert URL.imgix(pipeline, source_path: "/x.jpg") =~ "fill=solid&fill-color=80ff0000"
      assert URL.cloudinary(pipeline, source_path: "/x.jpg") =~ "b_rgb:ff000080"

      assert URL.cloudflare(pipeline, source_path: "/x.jpg") =~
               "background=rgba(255%2C0%2C0%2C0.502)/"

      assert URL.imagekit(pipeline, source_path: "/x.jpg") =~ "bg-FF000050"
    end

    test "is a form Cloudflare reads, which rejects eight hex digits" do
      for {color, written} <- [
            {"#ff0000", "%23ff0000"},
            {"#FF0000FF", "%23ff0000"},
            {"#f008", "rgba(255%2C0%2C0%2C0.533)"},
            {"#01020301", "rgba(1%2C2%2C3%2C0.004)"},
            {"#01020300", "rgba(1%2C2%2C3%2C0.0)"},
            {"#010203fe", "rgba(1%2C2%2C3%2C0.996)"},
            {"tomato", "tomato"},
            {"rebeccapurple", "%23663399"}
          ],
          pipeline <- [pad(color), %Pipeline{operations: [%Operations.Background{color: color}]}] do
        url = URL.cloudflare(pipeline, source_path: "/x.jpg")
        assert String.ends_with?(url, "background=#{written}/x.jpg")
      end
    end

    test "is transparent in each provider's form" do
      assert URL.imgix(pad(:transparent), source_path: "/x.jpg") =~ ~r/fill=solid(&|$)/
      refute URL.imgix(pad(:transparent), source_path: "/x.jpg") =~ "fill-color"
      refute URL.cloudinary(pad(:transparent), source_path: "/x.jpg") =~ "b_"
      assert URL.cloudflare(pad(:transparent), source_path: "/x.jpg") =~ "background=transparent"
      assert URL.imagekit(pad(:transparent), source_path: "/x.jpg") =~ "bg-FFFFFF00"
    end

    test "is the background colour when the resize has none" do
      pipeline = pad(nil, [%Operations.Background{color: "#00ff00"}])

      assert URL.imgix(pipeline, source_path: "/x.jpg") =~ "bg=00ff00"
      refute URL.imgix(pipeline, source_path: "/x.jpg") =~ "fill="
      assert URL.cloudinary(pipeline, source_path: "/x.jpg") =~ "b_rgb:00ff00"
      refute URL.cloudinary(pipeline, source_path: "/x.jpg") =~ "b_white"
      assert URL.imagekit(pipeline, source_path: "/x.jpg") =~ "bg-00FF00"
    end

    test "is not written for a resize that does not pad" do
      pipeline = %Pipeline{
        operations: [
          %Operations.Resize{width: 400, height: 400, fit: :cover, background: "#ff0000"}
        ]
      }

      for builder <- [:imgix, :cloudinary, :cloudflare, :imagekit] do
        refute apply(URL, builder, [pipeline, [source_path: "/x.jpg"]]) =~
                 ~r/ff0000|fill=solid|fill-color/i
      end
    end
  end

  describe "stages" do
    defp staged do
      %Pipeline{
        operations: [
          %Operations.Resize{width: 300, height: 300, fit: :cover},
          %Operations.Stage{},
          %Operations.Resize{width: 200, height: 100, fit: :squeeze}
        ],
        output: %Operations.Format{type: :webp, quality: 70}
      }
    end

    test "are written in order on Cloudinary, the output in the first" do
      assert URL.cloudinary(staged(), source_path: "/x.jpg") ==
               "/demo/image/upload/w_300,h_300,c_fill,f_webp,q_70/w_200,h_100,c_scale/x.jpg"
    end

    test "are written in order on ImageKit, the output in the first" do
      assert URL.imagekit(staged(), source_path: "/x.jpg") =~
               ~r{/tr:w-300,h-300,f-webp,q-70:w-200,h-100,c-force/x\.jpg$}
    end

    test "a rotation in a stage after the resize is one after the resize elsewhere" do
      resize = %Operations.Resize{width: 400, height: 300, fit: :cover}
      staged = %Pipeline{operations: [resize, %Operations.Stage{}, %Operations.Rotate{angle: 90}]}
      flat = %Pipeline{operations: [resize, %Operations.Rotate{angle: 90, before_resize: false}]}

      for builder <- [:cloudflare, :imgix, :iiif, :cloudinary, :imagekit] do
        assert apply(URL, builder, [staged, [source_path: "/x.jpg"]]) ==
                 apply(URL, builder, [flat, [source_path: "/x.jpg"]])
      end
    end
  end

  describe "Cloudinary effects" do
    defp effects_url(attributes) do
      attributes
      |> Image.Components.build_pipeline()
      |> URL.cloudinary(source_path: "/x.jpg")
    end

    test "each after the first is in a component of its own" do
      assert effects_url(%{width: 300, brightness: 1.4, contrast: 1.5}) ==
               "/demo/image/upload/w_300,e_brightness:40/e_contrast:71/x.jpg"

      assert effects_url(%{
               width: 300,
               format: :webp,
               quality: 50,
               rotate: 90,
               brightness: 1.4,
               contrast: 1.5,
               saturation: 0.5,
               gamma: 1.2,
               blur: 2.0,
               sharpen: 1.0,
               vignette: 0.5
             }) ==
               "/demo/image/upload/w_300,e_brightness:40,a_90,f_webp,q_50/e_contrast:71" <>
                 "/e_saturation:-50/e_gamma:20/e_blur:170/e_sharpen:100/e_vignette:50/x.jpg"
    end

    test "a trim is a component before the resize" do
      assert effects_url(%{width: 300, trim: true, brightness: 1.4, format: :webp}) ==
               "/demo/image/upload/e_trim:4,f_webp/w_300,e_brightness:40/x.jpg"

      assert effects_url(%{trim: true}) == "/demo/image/upload/e_trim:4/x.jpg"

      assert effects_url(%{trim: true, brightness: 1.4}) ==
               "/demo/image/upload/e_trim:4/e_brightness:40/x.jpg"
    end

    test "stay in the stage they are in" do
      pipeline = %Pipeline{
        operations: [
          %Operations.Resize{width: 300},
          %Operations.Adjust{brightness: 1.4, contrast: 1.5},
          %Operations.Stage{},
          %Operations.Resize{width: 100},
          %Operations.Blur{sigma: 1.0},
          %Operations.Sharpen{sigma: 1.0}
        ],
        output: nil
      }

      assert URL.cloudinary(pipeline, source_path: "/x.jpg") ==
               "/demo/image/upload/w_300,e_brightness:40/e_contrast:71" <>
                 "/w_100,e_blur:85/e_sharpen:100/x.jpg"
    end

    test "never write two e_ options in a component" do
      url =
        effects_url(%{
          width: 300,
          height: 200,
          fit: :pad_extract,
          trim: true,
          blur: 1.0,
          gamma: 2.0
        })

      assert url ==
               "/demo/image/upload/e_trim:4/w_300,h_200,c_crop,e_gamma:100/e_blur:85" <>
                 "/w_300,h_200,c_mpad,b_white/x.jpg"
    end
  end

  describe "an ImageKit crop placed in pixels" do
    test "is left out with a single dimension, except of an extract" do
      for {form, written} <- [crop_offset: "x-10,y-20", crop_center: "xc-10,yc-20"] do
        resize = %Operations.Resize{width: 300, fit: :cover, gravity: {form, 10, 20}}

        for {changes, path} <- [
              {%{}, "w-300"},
              {%{height: 200}, "w-300,h-200,#{written}"},
              {%{width: nil, height: 200}, "h-200"},
              {%{fit: :extract}, "w-300,cm-extract,#{written}"}
            ] do
          pipeline = %Pipeline{operations: [struct!(resize, changes)], output: nil}
          assert URL.imagekit(pipeline, source_path: "/x.jpg") == "/demo/tr:#{path}/x.jpg"
        end
      end
    end
  end

  describe "Cloudinary gravity" do
    @crops [cover: "fill", crop: "lfill", aspect_crop: "lfill", extract: "crop"]
    @whole [:contain, :scale_down, :squeeze, :outside, :scale_up] ++
             [:pad, :pad_scale_down, :pad_unscaled, :pad_extend]
    @image_gravities [
      auto: "g_auto",
      face: "g_face:center",
      pixel: "g_xy_center,x_100,y_80"
    ]

    defp placed_url(fit, gravity, options \\ []) do
      gravity = Map.get(%{pixel: {:pixel, 100, 80}}, gravity, gravity)
      resize = struct!(%Operations.Resize{width: 300, fit: fit, gravity: gravity}, options)
      URL.cloudinary(%Pipeline{operations: [resize], output: nil}, source_path: "/x.jpg")
    end

    test "that looks at the image or names a point in it is written with a fit that crops" do
      for {fit, crop} <- @crops, {gravity, written} <- @image_gravities do
        assert placed_url(fit, gravity) == "/demo/image/upload/w_300,c_#{crop},#{written}/x.jpg"
      end

      assert placed_url(:cover, :face, face_zoom: 0.7) ==
               "/demo/image/upload/w_300,c_fill,g_face:center,z_0.7/x.jpg"
    end

    test "and is left out with any other fit, with its zoom" do
      for fit <- @whole, {gravity, _} <- @image_gravities do
        assert placed_url(fit, gravity, face_zoom: 0.7) == placed_url(fit, :center)
      end
    end

    test "and with no size to crop to" do
      for {fit, _} <- @crops, {gravity, _} <- @image_gravities do
        assert placed_url(fit, gravity, width: nil) == placed_url(fit, :center, width: nil)
      end
    end

    test "on the compass is written with every fit" do
      assert placed_url(:pad, :north, height: 200) ==
               "/demo/image/upload/w_300,h_200,c_pad,g_north,b_white/x.jpg"

      assert placed_url(:contain, :north) == "/demo/image/upload/w_300,g_north/x.jpg"
    end
  end

  describe "a JPEG XL" do
    test "is written by Cloudinary and imgix, and by no other CDN" do
      pipeline = %Pipeline{
        operations: [%Operations.Resize{width: 300}],
        output: %Operations.Format{type: :jxl, quality: 80}
      }

      for {provider, url} <- [
            cloudinary: "/demo/image/upload/w_300,f_jxl,q_80/x.jpg",
            imgix: "/x.jpg?w=300&fm=jxl&q=80",
            cloudflare: "/cdn-cgi/image/width=300,fit=contain,quality=80/x.jpg",
            imagekit: "/demo/tr:w-300/x.jpg"
          ] do
        assert apply(URL, provider, [pipeline, [source_path: "/x.jpg"]]) == url
      end
    end
  end

  describe "a Cloudflare PNG" do
    test "is not asked for, which Cloudflare cannot do" do
      for {operations, written} <- [
            {[], "metadata=copyright"},
            {[%Operations.Resize{width: 300}], "width=300,fit=contain"}
          ] do
        pipeline = %Pipeline{operations: operations, output: %Operations.Format{type: :png}}

        assert URL.cloudflare(pipeline, source_path: "/x.jpg") ==
                 "/cdn-cgi/image/#{written}/x.jpg"
      end

      assert URL.cloudflare(%Pipeline{operations: [], output: nil}, source_path: "/x.jpg") ==
               "/cdn-cgi/image/format=auto/x.jpg"
    end
  end

  describe "a baseline or progressive JPEG" do
    defp jpeg_url(provider, fields) do
      format = struct!(%Operations.Format{quality: nil}, fields)
      pipeline = %Pipeline{operations: [], output: format}
      apply(URL, provider, [pipeline, [source_path: "/x.jpg"]])
    end

    test "is written in each CDN's own form" do
      for {fields, cloudflare, cloudinary, imgix, imagekit} <- [
            {[type: :baseline_jpeg], "format=baseline-jpeg", "f_jpg,fl_progressive:none",
             "fm=jpg", "f-jpg"},
            {[type: :jpeg, progressive: false], "format=baseline-jpeg",
             "f_jpg,fl_progressive:none", "fm=jpg", "f-jpg"},
            {[type: :jpeg, progressive: true], "format=jpeg", "f_jpg,fl_progressive", "fm=pjpg",
             "f-jpg,pr-true"},
            {[type: :jpeg], "format=jpeg", "f_jpg", "fm=jpg", "f-jpg"},
            {[type: :jpeg, progressive: {:above_pixels, 16_384}], "format=jpeg", "f_jpg",
             "fm=jpg", "f-jpg"},
            {[type: :png, progressive: true], "metadata=copyright", "f_png", "fm=png", "f-png"},
            {[type: :jpeg, quality: 80, progressive: {:above_pixels, 13_000}],
             "format=jpeg,quality=80", "f_jpg,q_80,fl_progressive", "fm=jpg&q=80", "f-jpg"},
            {[type: :jpeg, quality: 80], "format=jpeg,quality=80", "f_jpg,q_80", "fm=jpg&q=80",
             "f-jpg"},
            {[type: :jpeg, quality: 85, progressive: {:above_pixels, 13_000}], "format=jpeg",
             "f_jpg", "fm=jpg&q=85", "f-jpg,q-85"}
          ] do
        assert jpeg_url(:cloudflare, fields) == "/cdn-cgi/image/#{cloudflare}/x.jpg"
        assert jpeg_url(:cloudinary, fields) == "/demo/image/upload/#{cloudinary}/x.jpg"
        assert jpeg_url(:imgix, fields) == "/x.jpg?#{imgix}"
        assert jpeg_url(:imagekit, fields) == "/demo/tr:#{imagekit}/x.jpg"
      end
    end
  end

  describe "where no face is found" do
    defp face_url(provider, fallback, fields \\ []) do
      resize = %Operations.Resize{width: 300, height: 100, fit: :cover, gravity: :face}
      effect_url(provider, struct!(resize, [{:face_fallback, fallback} | fields]))
    end

    test "Cloudinary falls back to the gravity after g_face" do
      for {fallback, written} <- [
            {:north, "g_face"},
            {:center, "g_face:center"},
            {:auto, "g_face:auto"},
            {{:pixel, 600, 500}, "g_face:xy_center,x_600,y_500"},
            {{:pixel, 0, 0}, "g_face:xy_center,x_0,y_0"},
            {:south, "g_face:center"},
            {{:focal, 0.2, 0.9}, "g_face:center"},
            {{:pixel, -1, 5}, "g_face:center"},
            {:face, "g_face:center"},
            {nil, "g_face:center"}
          ] do
        assert face_url(:cloudinary, fallback) ==
                 "/demo/image/upload/w_300,h_100,c_fill,#{written}/x.jpg"
      end

      relative = [width: {:relative, 0.5, :nearest}, height: {:relative, 0.2, :nearest}]

      assert face_url(:cloudinary, {:pixel, 600, 500}, relative) ==
               "/demo/image/upload/w_0.5,h_0.2,c_fill,g_face:center/x.jpg"
    end

    test "imgix falls back to the rest of the crop list" do
      for {fallback, written} <- [
            {:center, "crop=faces"},
            {:north, "crop=faces%2Ctop"},
            {:south_west, "crop=faces%2Cbottom%2Cleft"},
            {:auto, "crop=faces%2Centropy"},
            {{:focal, 0.2, 0.9}, "crop=faces%2Cfocalpoint&fp-x=0.2&fp-y=0.9"},
            {{:focal, 2, 0.9}, "crop=faces"},
            {{:pixel, 600, 500}, "crop=faces"},
            {:face, "crop=faces"},
            {nil, "crop=faces"}
          ] do
        assert face_url(:imgix, fallback) == "/x.jpg?w=300&h=100&fit=crop&#{written}"
      end
    end

    test "Cloudflare and ImageKit fall back to the centre and write none" do
      for provider <- [:cloudflare, :imagekit] do
        assert face_url(provider, :north) == face_url(provider, :center)
      end
    end
  end

  describe "Cloudinary offsets" do
    test "moves an extract from where its gravity puts it" do
      for {x_position, y_position, written} <- [
            {{:center_up, 10}, {:start, 20}, ",x_10,y_20"},
            {{:start, -5}, {:start, 7}, ",x_-5,y_7"},
            {{:end, -5}, {:center_up, 7}, ""},
            {{:end, 5}, {:center_up, -7}, ""},
            {{:center, 0}, {:center, 0}, ""}
          ] do
        resize = %Operations.Resize{
          width: 300,
          height: 60,
          fit: :extract,
          gravity: :east,
          x_position: x_position,
          y_position: y_position
        }

        assert effect_url(:cloudinary, resize) ==
                 "/demo/image/upload/w_300,h_60,c_crop,g_east#{written}/x.jpg"
      end
    end
  end

  describe "Cloudinary :pad_extract" do
    defp pad_extract(ops \\ [], fields \\ []) do
      resize = struct!(%Operations.Resize{width: 1200, height: 300, fit: :pad_extract}, fields)
      URL.cloudinary(%Pipeline{operations: [resize | ops], output: nil}, source_path: "/x.jpg")
    end

    test "is a plain resize with one side, as on every provider" do
      for side <- [:width, :height], gravity <- [:center, :north, {:crop_offset, 10, 20}] do
        fields = [{side, 300}, {:dpr, 2}]
        resize = struct!(%Operations.Resize{fit: :pad_extract, gravity: gravity}, fields)
        plain = struct!(%Operations.Resize{fit: :contain}, fields)

        for provider <- [:cloudflare, :cloudinary, :imgix, :iiif] do
          assert effect_url(provider, %{resize | background: "#ff0000"}) ==
                   effect_url(provider, plain)
        end
      end

      assert effect_url(:cloudinary, %Operations.Resize{width: 300, fit: :pad_extract}) ==
               "/demo/image/upload/w_300/x.jpg"

      assert effect_url(:imagekit, %Operations.Resize{width: 300, fit: :pad_extract}) ==
               "/demo/tr:w-300,cm-pad_extract/x.jpg"
    end

    test "writes no offset of the padding on its cut" do
      fields = [gravity: :north, x_position: {:center_up, 30}, y_position: {:start, 40}]

      assert pad_extract([], fields) ==
               "/demo/image/upload/w_1200,h_300,c_crop,g_north" <>
                 "/w_1200,h_300,c_mpad,x_30,y_40,b_white/x.jpg"
    end

    test "cuts by the gravity and pads around the middle" do
      for {gravity, placed} <- [
            {:north, "g_north"},
            {:south_east, "g_south_east"},
            {:auto, "g_auto"},
            {:face, "g_face:center"},
            {{:pixel, 10, 20}, "g_xy_center,x_10,y_20"},
            {{:crop_offset, 10, 50}, "x_10,y_50"},
            {{:crop_center, 700, 200}, "x_100,y_50"},
            {{:crop_center, 10, 20}, "x_0,y_0"}
          ] do
        assert pad_extract([], gravity: gravity) ==
                 "/demo/image/upload/w_1200,h_300,c_crop,#{placed}" <>
                   "/w_1200,h_300,c_mpad,b_white/x.jpg"
      end

      for gravity <- [{:xy, 0.1, 0.2}, {:focal, 0.1, 0.2}, {:crop_center, -1, nil}] do
        assert pad_extract([], gravity: gravity) == pad_extract()
      end
    end

    test "places a cut by its centre in a box of device pixels" do
      assert pad_extract([], gravity: {:crop_center, 700, 200}, width: 600, height: 150, dpr: 2) ==
               "/demo/image/upload/w_600,h_150,dpr_2,c_crop,x_100,y_50" <>
                 "/w_600,h_150,dpr_2,c_mpad,b_white/x.jpg"
    end

    test "is a centred crop to the box, then a pad that never scales" do
      assert pad_extract() ==
               "/demo/image/upload/w_1200,h_300,c_crop/w_1200,h_300,c_mpad,b_white/x.jpg"
    end

    test "pads with the background colour" do
      assert pad_extract([%Operations.Background{color: "#ff0000"}]) =~
               "/w_1200,h_300,c_mpad,b_rgb:ff0000/"
    end

    test "keeps the stage's other ops with the crop and a later rotation after the pad" do
      assert pad_extract([
               %Operations.Rotate{angle: 90, before_resize: false},
               %Operations.Blur{sigma: 2.0}
             ]) ==
               "/demo/image/upload/w_1200,h_300,c_crop,e_blur:170/w_1200,h_300,c_mpad,b_white/a_90/x.jpg"
    end
  end

  describe ":pad_extend" do
    test "is imgix fit=clamp, which takes no padding colour" do
      resize = %Operations.Resize{width: 400, height: 400, fit: :pad_extend}
      pipeline = %Pipeline{operations: [resize, %Operations.Background{color: "#ff0000"}]}
      url = URL.imgix(pipeline, source_path: "/x.jpg")

      assert url =~ "fit=clamp"
      refute url =~ "fill"
    end
  end
end
