defmodule Image.Components.IIIFTest do
  @moduledoc """
  Unit tests for `Image.Components.URL.iiif/2`. Covers the five
  positional URL segments — region / size / rotation / quality /
  format — plus identifier encoding and the documented conformance
  gaps (`fit: :cover`, effects, vignette, tint, face_zoom dropped).

  Tagged `:iiif`; included in the default suite.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Image.Components.URL
  alias Image.Plug.Pipeline
  alias Image.Plug.Pipeline.Operations
  alias Image.Plug.Provider.IIIF.Options, as: IIIFOptions

  @moduletag :iiif

  describe "default URL shape" do
    test "empty pipeline → /full/max/0/default.jpg" do
      assert URL.iiif(%Pipeline{operations: [], output: nil}, source_path: "/cat.jpg") ==
               "/iiif/3/cat.jpg/full/max/0/default.jpg"
    end

    test "host is prepended verbatim" do
      url =
        URL.iiif(%Pipeline{operations: [], output: nil},
          source_path: "/cat.jpg",
          host: "https://iiif.example.org"
        )

      assert url == "https://iiif.example.org/iiif/3/cat.jpg/full/max/0/default.jpg"
    end

    test ":iiif_prefix overrides the default" do
      url =
        URL.iiif(%Pipeline{operations: [], output: nil},
          source_path: "/cat.jpg",
          iiif_prefix: "/cantaloupe/iiif/3"
        )

      assert url == "/cantaloupe/iiif/3/cat.jpg/full/max/0/default.jpg"
    end
  end

  describe "identifier encoding" do
    test "leading slash is stripped" do
      url = URL.iiif(%Pipeline{operations: [], output: nil}, source_path: "/cat.jpg")
      assert url =~ "/iiif/3/cat.jpg/"
    end

    test "embedded slashes are percent-encoded as %2F" do
      url = URL.iiif(%Pipeline{operations: [], output: nil}, source_path: "/sub/cat.jpg")
      assert url =~ "/iiif/3/sub%2Fcat.jpg/"
    end

    test "spaces and reserved chars are percent-encoded" do
      url = URL.iiif(%Pipeline{operations: [], output: nil}, source_path: "/sub dir/cat&dog.jpg")
      assert url =~ "/iiif/3/sub%20dir%2Fcat%26dog.jpg/"
    end
  end

  describe "region segment" do
    defp region_url(crop) do
      URL.iiif(%Pipeline{operations: [crop], output: nil}, source_path: "/x.jpg")
    end

    test "is written in pixels, percentages or square" do
      for {crop, region} <- [
            {%Operations.Crop{x: 10, y: 20, width: 300, height: 200}, "10,20,300,200"},
            {%Operations.Crop{x: 10.4, y: 19.6, width: 299.5, height: 0.2}, "10,20,300,1"},
            {%Operations.Crop{x: -5, y: 0, width: 0, height: 10}, "0,0,1,10"},
            {%Operations.Crop{x: 12.5, y: 0, width: 50, height: 100, units: :percent},
             "pct:12.5,0,50,100"},
            {%Operations.Crop{units: :square}, "square"},
            {%Operations.Crop{x: "1", y: 0, width: 10, height: 10}, "full"}
          ] do
        assert region_url(crop) =~ "/x.jpg/#{region}/max/0/"
      end
    end

    test "comes back from image_plug as it was written" do
      for region <- ["10,20,300,200", "pct:12.5,0,50,100", "square"] do
        assert {:ok, parsed} = IIIFOptions.parse({region, "max", "0", "default.jpg"})
        crop = Enum.find(parsed.operations, &match?(%Operations.Crop{}, &1))
        assert region_url(crop) =~ "/x.jpg/#{region}/max/0/"
      end
    end

    test "is the component's region" do
      for {region, written} <- [
            {:square, "square"},
            {{:pixels, 10, 20, 300, 200}, "10,20,300,200"},
            {{:percent, 0, 0, 100, 100}, "pct:0,0,100,100"},
            {:full, "full"},
            {:round, "full"}
          ] do
        pipeline = Image.Components.build_pipeline(%{region: region})
        assert URL.iiif(pipeline, source_path: "/x.jpg") =~ "/x.jpg/#{written}/max/0/"
      end
    end
  end

  describe "size segment" do
    test "^max only for the largest size that may enlarge" do
      for {upscale?, size} <- [{true, "^max"}, {false, "max"}] do
        resize = %Operations.Resize{largest?: true, upscale?: upscale?}
        pipeline = %Pipeline{operations: [resize], output: nil}
        assert URL.iiif(pipeline, source_path: "/x.jpg") =~ "/full/#{size}/0/"

        assert {:ok, parsed} = IIIFOptions.parse({"full", size, "0", "default.jpg"})
        assert URL.iiif(parsed, source_path: "/x.jpg") =~ "/full/#{size}/0/"
      end

      for resize <- [
            %Operations.Resize{upscale?: true},
            %Operations.Resize{width: 400, largest?: true}
          ] do
        pipeline = %Pipeline{operations: [resize], output: nil}
        refute URL.iiif(pipeline, source_path: "/x.jpg") =~ "^max"
      end
    end

    test "width only → w," do
      pipeline = %Pipeline{
        operations: [%Operations.Resize{width: 600, upscale?: false}],
        output: nil
      }

      assert URL.iiif(pipeline, source_path: "/x.jpg") =~ "/full/600,/0/"
    end

    test "height only → ,h" do
      pipeline = %Pipeline{
        operations: [%Operations.Resize{height: 400, upscale?: false}],
        output: nil
      }

      assert URL.iiif(pipeline, source_path: "/x.jpg") =~ "/full/,400/0/"
    end

    test "fit: :contain → !w,h" do
      pipeline = %Pipeline{
        operations: [%Operations.Resize{width: 600, height: 400, fit: :contain, upscale?: false}],
        output: nil
      }

      assert URL.iiif(pipeline, source_path: "/x.jpg") =~ "/full/!600,400/0/"
    end

    test "fit: :squeeze → w,h (distort)" do
      pipeline = %Pipeline{
        operations: [%Operations.Resize{width: 600, height: 400, fit: :squeeze, upscale?: false}],
        output: nil
      }

      assert URL.iiif(pipeline, source_path: "/x.jpg") =~ "/full/600,400/0/"
    end

    test "upscale?: true prepends ^" do
      pipeline = %Pipeline{
        operations: [%Operations.Resize{width: 600, upscale?: true}],
        output: nil
      }

      assert URL.iiif(pipeline, source_path: "/x.jpg") =~ "/full/^600,/0/"
    end

    test "a Resize with no size → max" do
      for fit <- [:contain, :cover, :squeeze, :scale_down, :pad_extract] do
        pipeline = %Pipeline{
          operations: [%Operations.Resize{fit: fit, gravity: :face}],
          output: nil
        }

        assert URL.iiif(pipeline, source_path: "/x.jpg") =~ "/full/max/0/"
      end
    end

    test "dpr → the size in device pixels" do
      for {fields, size} <- [
            {%{width: 400, dpr: 2}, "^800,"},
            {%{height: 300, dpr: 3}, "^,900"},
            {%{width: 400, height: 300, dpr: 2}, "^!800,600"},
            {%{width: 400, height: 300, dpr: 2, fit: :squeeze}, "^800,600"},
            {%{width: 400, dpr: 2, fit: :scale_down}, "800,"},
            {%{width: 400, dpr: 1.5}, "^600,"},
            {%{width: 333, height: 101, dpr: 1.5}, "^!500,152"},
            {%{width: 400, dpr: 0.5}, "^200,"},
            {%{width: 1, dpr: 0.1}, "^1,"},
            {%{width: 100.4, dpr: 2}, "^201,"},
            {%{width: {:relative, 0.5, :nearest}, dpr: 1.5}, "^pct:75"},
            {%{width: 400, dpr: 0}, "^400,"},
            {%{width: 400, dpr: "2"}, "^400,"},
            {%{width: 400, dpr: 1}, "^400,"},
            {%{width: 400, dpr: nil}, "^400,"},
            {%{width: 400, dpr: 2, fit: :pad_extract}, "^800,"},
            {%{width: 400, height: 300, dpr: 2, fit: :pad_extract}, "max"},
            {%{dpr: 2}, "max"}
          ] do
        pipeline = %Pipeline{operations: [struct!(Operations.Resize, fields)], output: nil}
        assert URL.iiif(pipeline, source_path: "/x.jpg") =~ "/full/#{size}/0/"
      end
    end

    test "dpr with a quarter turn → the turned size in device pixels" do
      ops = [
        %Operations.Resize{width: 400, height: 300, dpr: 2},
        %Operations.Rotate{angle: 90, before_resize: true}
      ]

      assert URL.iiif(%Pipeline{operations: ops, output: nil}, source_path: "/x.jpg") =~
               "/full/^!600,800/90/"
    end

    test "no Resize → max" do
      assert URL.iiif(%Pipeline{operations: [], output: nil}, source_path: "/x.jpg") =~
               "/full/max/0/"
    end
  end

  describe "rotation segment" do
    test "Rotate{angle: 0} → 0" do
      pipeline = %Pipeline{operations: [%Operations.Rotate{angle: 0}], output: nil}
      assert URL.iiif(pipeline, source_path: "/x.jpg") =~ "/full/max/0/"
    end

    test "Rotate{angle: 90} → 90" do
      pipeline = %Pipeline{operations: [%Operations.Rotate{angle: 90}], output: nil}
      assert URL.iiif(pipeline, source_path: "/x.jpg") =~ "/full/max/90/"
    end

    test "Rotate{angle: 45} → 45 (arbitrary angles allowed in 3.0)" do
      pipeline = %Pipeline{operations: [%Operations.Rotate{angle: 45}], output: nil}
      assert URL.iiif(pipeline, source_path: "/x.jpg") =~ "/full/max/45/"
    end
  end

  describe "quality segment" do
    test "Adjust{saturation: 0.0} → gray" do
      pipeline = %Pipeline{operations: [%Operations.Adjust{saturation: 0.0}], output: nil}
      assert URL.iiif(pipeline, source_path: "/x.jpg") =~ "/0/gray.jpg"
    end

    test "Threshold → bitonal, and back" do
      for threshold <- [%Operations.Threshold{}, %Operations.Threshold{level: 64}] do
        pipeline = %Pipeline{operations: [threshold], output: nil}
        assert URL.iiif(pipeline, source_path: "/x.jpg") =~ "/0/bitonal.jpg"
      end

      assert {:ok, parsed} = IIIFOptions.parse({"full", "max", "0", "bitonal.jpg"})
      assert URL.iiif(parsed, source_path: "/x.jpg") =~ "/0/bitonal.jpg"

      pipeline = Image.Components.build_pipeline(%{iiif_quality: :bitonal})
      assert [%Operations.Threshold{level: 128}] = pipeline.operations
      assert URL.iiif(pipeline, source_path: "/x.jpg") =~ "/0/bitonal.jpg"
    end

    test "a Posterize is not bitonal, which is black and white" do
      pipeline = %Pipeline{operations: [%Operations.Posterize{levels: 2}], output: nil}
      assert URL.iiif(pipeline, source_path: "/x.jpg") =~ "/0/default.jpg"
    end

    test "no quality-implying op → default" do
      assert URL.iiif(%Pipeline{operations: [], output: nil}, source_path: "/x.jpg") =~
               "/0/default.jpg"
    end
  end

  describe "format extension" do
    test ":jpeg → .jpg" do
      pipeline = %Pipeline{operations: [], output: %Operations.Format{type: :jpeg, quality: 80}}
      assert URL.iiif(pipeline, source_path: "/x.jpg") =~ "default.jpg"
    end

    test ":webp → .webp" do
      pipeline = %Pipeline{operations: [], output: %Operations.Format{type: :webp, quality: 80}}
      assert URL.iiif(pipeline, source_path: "/x.jpg") =~ "default.webp"
    end

    test ":tiff → .tif" do
      pipeline = %Pipeline{operations: [], output: %Operations.Format{type: :tiff, quality: 80}}
      assert URL.iiif(pipeline, source_path: "/x.jpg") =~ "default.tif"
    end

    test ":auto + :iiif_format option → falls back to the option" do
      pipeline = %Pipeline{operations: [], output: %Operations.Format{type: :auto, quality: 80}}
      url = URL.iiif(pipeline, source_path: "/x.jpg", iiif_format: :png)
      assert url =~ "default.png"
    end

    test ":auto with no :iiif_format option → falls back to .jpg" do
      pipeline = %Pipeline{operations: [], output: %Operations.Format{type: :auto, quality: 80}}
      assert URL.iiif(pipeline, source_path: "/x.jpg") =~ "default.jpg"
    end
  end

  describe "documented conformance gaps (silently dropped)" do
    test "Blur is dropped" do
      pipeline = %Pipeline{operations: [%Operations.Blur{sigma: 5.0}], output: nil}
      url = URL.iiif(pipeline, source_path: "/x.jpg")
      refute url =~ "blur"
      assert url =~ "/full/max/0/default.jpg"
    end

    test "Vignette is dropped" do
      pipeline = %Pipeline{operations: [%Operations.Vignette{strength: 0.6}], output: nil}
      url = URL.iiif(pipeline, source_path: "/x.jpg")
      refute url =~ "vignette"
    end

    test "Tint is dropped" do
      pipeline = %Pipeline{operations: [%Operations.Tint{color: [128, 80, 200]}], output: nil}
      url = URL.iiif(pipeline, source_path: "/x.jpg")
      refute url =~ "tint"
      refute url =~ "monochrome"
    end

    test "Resize.face_zoom is dropped" do
      pipeline = %Pipeline{
        operations: [%Operations.Resize{width: 600, gravity: :face, face_zoom: 0.7}],
        output: nil
      }

      url = URL.iiif(pipeline, source_path: "/x.jpg")
      refute url =~ "face"
      refute url =~ "zoom"
    end

    test "non-grayscale Adjust is dropped — quality stays default" do
      pipeline = %Pipeline{
        operations: [
          %Operations.Adjust{brightness: 1.4, contrast: 1.2, saturation: 1.0, gamma: 1.0}
        ],
        output: nil
      }

      assert URL.iiif(pipeline, source_path: "/x.jpg") =~ "/0/default.jpg"
    end
  end

  describe "properties" do
    property "every URL has exactly 5 segments after the prefix" do
      check all(
              width <- one_of([constant(nil), integer(50..2000)]),
              height <- one_of([constant(nil), integer(50..2000)]),
              rotate <- integer(0..360),
              upscale? <- boolean(),
              format <- member_of([:auto, :jpeg, :png, :webp, :avif, :tiff, :jp2])
            ) do
        pipeline = %Pipeline{
          operations: [
            %Operations.Resize{width: width, height: height, fit: :contain, upscale?: upscale?},
            %Operations.Rotate{angle: rotate}
          ],
          output: %Operations.Format{type: format, quality: 80}
        }

        url = URL.iiif(pipeline, source_path: "/x.jpg")

        # /iiif/3/<id>/<region>/<size>/<rotation>/<quality>.<format>
        # → 7 leading segments after splitting on /
        segments =
          url
          |> String.trim_leading("/")
          |> String.split("/")

        assert length(segments) == 7, "expected 7 path components in #{url}"
      end
    end

    property "identifier always lands at the right position" do
      check all(
              path <-
                one_of([
                  constant("/cat.jpg"),
                  constant("/sub/cat.jpg"),
                  constant("/sub dir/cat&dog.jpg"),
                  constant("/01234.tif")
                ])
            ) do
        url = URL.iiif(%Pipeline{operations: [], output: nil}, source_path: path)

        # The identifier is the third segment (`iiif`, `3`, identifier).
        ["", "iiif", "3", id | _rest] = String.split(url, "/")

        # Identifier must round-trip: decoding it must reproduce the
        # original (less the leading `/`).
        assert URI.decode(id) == String.trim_leading(path, "/")
      end
    end
  end
end
