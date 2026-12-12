defmodule Image.Components.Signing.CloudinaryTest do
  use ExUnit.Case, async: true

  alias Image.Components.Signing.Cloudinary

  # URLs signed by the Cloudinary Node SDK 2 with `long_url_signature` and
  # the API secret `b`.
  @sdk_urls [
    "/demo/image/upload/s--_fidY1CL_Wk_qi31pvw7DH5K-HhCoAHB--/c_fit,h_200,w_300/cat.jpg",
    "/demo/image/upload/s--1cmIeW6vDA62iKA1MDxuETY26JYhSOeo--/c_fit,h_200,w_300/cat%402x.png",
    "/demo/image/upload/s--RBYqrRfA6lmfYa-hoxqFh6oy2SNflI3o--/c_fit,h_200,w_300/a%20b/c%2Bd.jpg",
    "/demo/image/upload/s--KRZPaMxjqBEvpDQCMHrylyZPHAXVoJZJ--/c_fit,h_200,w_300/%C3%BC/%C3%A9%26x%3D1%3By.jpg",
    "/demo/image/upload/s--W8eT3d3CL1ZsmknnIVeOjiePZYg5XzdM--/c_fit,h_200,w_300/products/v2/cat.jpg",
    "/demo/image/upload/s--OMhRd38hocAYnFGwWL3YyaOEznh09HKo--/c_fit,h_200,w_300/it's%20(1)!.jpg",
    "/demo/image/upload/s--A7-X_XPvRSMw3jZ8TwmHF1-SY_7mW76L--/c_fit,h_200,w_300/a%2Cb%24c.jpg",
    "/demo/image/upload/s--kAeQxeWHA_Ut-VoOVcxJm0AMHG35e0I---/c_fit,h_200,w_300/v1234/a/cat.jpg"
  ]

  doctest Cloudinary

  describe "sign/3" do
    test "signs as Cloudinary's SDK does" do
      for url <- @sdk_urls do
        unsigned = String.replace(url, ~r"/s--[A-Za-z0-9_-]{32}--", "")
        assert Cloudinary.sign(unsigned, ["b"]) == url
      end
    end

    test "writes the source escaped as it is signed" do
      for source <- ["cat@2x.png", "cat%402x.png"] do
        assert Cloudinary.sign("/demo/image/upload/c_fit,h_200,w_300/#{source}", ["b"]) ==
                 "/demo/image/upload/s--1cmIeW6vDA62iKA1MDxuETY26JYhSOeo--/c_fit,h_200,w_300/cat%402x.png"
      end
    end

    test "does not sign the version, the query or what is before the delivery type" do
      signature = signature("/demo/image/upload/w_200/a/cat.jpg")

      for path <- [
            "/demo/image/upload/w_200/v1234/a/cat.jpg",
            "/demo/image/upload/w_200/a/cat.jpg?vsn=d",
            "/other/image/upload/w_200/a/cat.jpg",
            "/img/demo/image/upload/w_200/a/cat.jpg",
            "/image/upload/w_200/a/cat.jpg",
            "/demo/image/authenticated/w_200/a/cat.jpg"
          ] do
        assert signature(path) == signature
      end

      refute signature("/demo/image/upload/w_200/a/v2/cat.jpg") == signature
      refute signature("/demo/image/upload/w_201/a/cat.jpg") == signature
    end

    test "inserts the signature after the delivery type" do
      assert Cloudinary.sign("/img/demo/image/upload/w_200/v1/cat.jpg?vsn=d", ["k"]) =~
               ~r"^/img/demo/image/upload/s--[A-Za-z0-9_-]{32}--/w_200/v1/cat\.jpg\?vsn=d$"
    end

    test "a file named as a version is the source" do
      assert signature("/demo/image/upload/v12") == signature("/demo/image/upload/v1/v12")
    end

    test "uses the first key when several are given" do
      path = "/demo/image/upload/w_200/cat.jpg"

      assert Cloudinary.sign(path, ["primary", "rotated"]) == Cloudinary.sign(path, ["primary"])
      refute Cloudinary.sign(path, ["rotated"]) == Cloudinary.sign(path, ["primary"])
    end

    test "a path that is not a Cloudinary one, or is badly escaped, does not raise" do
      for path <- ["", "/", "/cat.jpg", "/demo/image/upload", "/demo/image/upload/%zz.jpg"] do
        assert Cloudinary.sign(path, ["k"]) =~ ~r"s--[A-Za-z0-9_-]{32}--"
      end
    end
  end

  defp signature(path) do
    [signature] =
      Regex.run(~r"s--(.{32})--", Cloudinary.sign(path, ["k"]), capture: :all_but_first)

    signature
  end
end
