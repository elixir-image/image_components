defmodule Image.Components.URLSigningIntegrationTest do
  @moduledoc """
  Integration tests for the `:sign` option threaded through every
  `Image.Components.URL.<provider>/2` builder. Confirms that:

    * passing `sign: [keys]` produces a URL whose signature segment
      matches what the matching `Image.Components.Signing.<vendor>`
      module would produce on its own;
    * not passing `:sign` leaves the URL untouched (no signature
      segment appears);
    * `:sign_expires_at` is plumbed through.
  """

  use ExUnit.Case, async: true

  alias Image.Components.Signing
  alias Image.Components.URL
  alias Image.Plug.Pipeline
  alias Image.Plug.Pipeline.Operations

  @pipeline %Pipeline{
    operations: [%Operations.Resize{width: 200, upscale?: false}],
    output: nil
  }

  describe "no :sign option" do
    test "Cloudflare URL has no ?sig=" do
      url = URL.cloudflare(@pipeline, source_path: "/cat.jpg")
      refute url =~ "sig="
    end

    test "Cloudinary URL has no /s--…--/" do
      url = URL.cloudinary(@pipeline, source_path: "/cat.jpg")
      refute url =~ "/s--"
    end

    test "imgix URL has no &s=" do
      url = URL.imgix(@pipeline, source_path: "/cat.jpg")
      refute url =~ "s="
    end

    test "ImageKit URL has no ik-s=" do
      url = URL.imagekit(@pipeline, source_path: "/cat.jpg")
      refute url =~ "ik-s="
    end
  end

  describe ":sign with keys" do
    test "Cloudflare appends ?sig=<hex>" do
      url = URL.cloudflare(@pipeline, source_path: "/cat.jpg", sign: ["secret"])
      assert url =~ ~r/\?sig=[0-9a-f]{64}$/
    end

    test "Cloudinary inserts /s--<base64url>--/" do
      url = URL.cloudinary(@pipeline, source_path: "/cat.jpg", sign: ["api_secret"])
      assert url =~ ~r"/s--[A-Za-z0-9_-]{32}--/"
    end

    test "imgix appends &s=<hex>" do
      url = URL.imgix(@pipeline, source_path: "/cat.jpg", sign: ["secret"])
      assert url =~ ~r/[?&]s=[0-9a-f]{32}$/
    end

    test "ImageKit appends ?ik-s=<sha1-hex>" do
      url = URL.imagekit(@pipeline, source_path: "/cat.jpg", sign: ["k"])
      assert url =~ ~r/[?&]ik-s=[0-9a-f]{40}$/
    end

    test "host is preserved across signing (origin not signed)" do
      url =
        URL.cloudflare(@pipeline,
          source_path: "/cat.jpg",
          host: "https://images.example.com",
          sign: ["secret"]
        )

      assert String.starts_with?(url, "https://images.example.com/cdn-cgi/image/")
      assert url =~ ~r/\?sig=[0-9a-f]{64}$/
    end
  end

  describe ":sign_expires_at" do
    test "Cloudflare propagates exp= and re-signs" do
      url =
        URL.cloudflare(@pipeline,
          source_path: "/cat.jpg",
          sign: ["secret"],
          sign_expires_at: 1_900_000_000
        )

      assert url =~ ~r/\?exp=1900000000&sig=[0-9a-f]{64}$/
    end

    test "imgix propagates expires= and re-signs" do
      url =
        URL.imgix(@pipeline,
          source_path: "/cat.jpg",
          sign: ["secret"],
          sign_expires_at: 1_900_000_000
        )

      assert url =~ ~r/[?&]expires=1900000000&s=[0-9a-f]{32}$/
    end

    test "ImageKit propagates ik-t= and re-signs" do
      url =
        URL.imagekit(@pipeline,
          source_path: "/cat.jpg",
          sign: ["k"],
          sign_expires_at: 1_900_000_000
        )

      assert url =~ ~r/[?&]ik-t=1900000000&ik-s=[0-9a-f]{40}$/
    end
  end

  describe "invalid signing options" do
    test "leave the URL unsigned rather than raising" do
      unsigned = URL.cloudflare(@pipeline, source_path: "/cat.jpg")

      for sign <- [[], "secret", :secret, :"", [""], [nil], ["ok", 1], %{keys: ["k"]}, 42] do
        for builder <- [:cloudflare, :cloudinary, :imgix, :imagekit, :iiif] do
          url = apply(URL, builder, [@pipeline, [source_path: "/cat.jpg", sign: sign]])
          refute url =~ ~r/[?&](sig|s|ik-s)=|s--/
        end

        assert URL.cloudflare(@pipeline, source_path: "/cat.jpg", sign: sign) == unsigned
      end
    end

    test "an invalid expiry never yields a signed URL without one" do
      for expires_at <- ["1900000000", 1.9e9, ~D[2030-01-01], :never, ""] do
        url =
          URL.cloudflare(@pipeline,
            source_path: "/cat.jpg",
            sign: ["secret"],
            sign_expires_at: expires_at
          )

        assert url == URL.cloudflare(@pipeline, source_path: "/cat.jpg")
      end
    end
  end

  describe "sign/3" do
    test "signs a hand-built URL as Image.Plug.Signing verifies it" do
      url = URL.sign("/img/iiif/3/cat.jpg/0,0,512,512/512,512/0/default.jpg", :iiif, sign: ["k"])
      assert Image.Plug.Signing.verify(url, ["k"], required?: true) == :ok
    end

    test "signs only the path of an absolute URL" do
      url = URL.sign("https://cdn.example.com/img/cat.jpg", :cloudflare, sign: ["k"])
      "https://cdn.example.com" <> path = url
      assert Image.Plug.Signing.verify(path, ["k"], required?: true) == :ok
    end

    test "ImageKit signs what follows the host and endpoint, as the builder is given them" do
      signed = fn url ->
        Regex.run(~r/ik-s=(.+)$/, url, capture: :all_but_first)
      end

      expected = signed.(Signing.ImageKit.sign("/demo/tr:w-200/cat.jpg", ["k"]))

      for options <- [
            [],
            [host: "https://ik.imagekit.io", imagekit_endpoint: "acme"],
            [host: "https://ik.imagekit.io", imagekit_endpoint: "acme/site"],
            [host: "/img"],
            [host: "https://example.com/img", imagekit_endpoint: "acme"]
          ] do
        url = URL.imagekit(@pipeline, [source_path: "/cat.jpg", sign: ["k"]] ++ options)
        unsigned = URL.imagekit(@pipeline, [source_path: "/cat.jpg"] ++ options)

        assert signed.(url) == expected
        assert URL.sign(unsigned, :imagekit, [sign: ["k"]] ++ options) == url
      end

      assert signed.(
               URL.sign("https://ik.imagekit.io/acme/tr:w-200/cat.jpg", :imagekit, sign: ["k"])
             ) == expected
    end

    test "returns the URL unchanged without valid signing options or provider" do
      assert URL.sign("/cat.jpg", :iiif, []) == "/cat.jpg"
      assert URL.sign("/cat.jpg", :iiif, sign: []) == "/cat.jpg"
      assert URL.sign("/cat.jpg", :unknown, sign: ["k"]) == "/cat.jpg"
    end
  end
end
