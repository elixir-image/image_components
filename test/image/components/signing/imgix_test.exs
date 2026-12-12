defmodule Image.Components.Signing.ImgixTest do
  use ExUnit.Case, async: true

  alias Image.Components.Signing.Imgix

  # The signed URLs of the imgix blueprint, for the token `FOO123bar`.
  @documented_urls [
    "/users/1.png?s=6797c24146142d5b40bde3141fd3600c",
    "/users/1.png?w=400&h=300&s=c7b86f666a832434dd38577e38cf86d1",
    "/http%3A%2F%2Favatars.com%2Fjohn-smith.png?s=493a52f008c91416351f8b33d4883135",
    "/http%3A%2F%2Favatars.com%2Fjohn-smith.png?w=400&h=300&s=61ea1cc7add87653bb0695fe25f2b534"
  ]

  # URLs signed by imgix's js-core SDK 3 with the token `t`.
  @sdk_urls [
    "/cat.jpg?w=300&fit=crop&s=04da3ab371b1de632e2be319d8e01c65",
    "/cat@2x.png?w=300&fit=crop&s=3e6b457ddcb457ca9619f9fe110bb0a2",
    "/a%20b/c%2Bd.jpg?w=300&fit=crop&s=b30ab5b8c757e9a98b335302e9dbb8c3",
    "/%C3%BC/%C3%A9&x=1;y.jpg?w=300&fit=crop&s=db840a11f0b02f2754f2ecc112a397b1",
    "/products/v2/cat.jpg?w=300&fit=crop&s=f104d5d400b5a086641c75fb63df570f",
    "/it's%20(1)!.jpg?w=300&fit=crop&s=0f850f26b3ac5c64a37195f2d5790b8e",
    "/a,b$c.jpg?w=300&fit=crop&s=4788b662cac366cc8475db50dfc01d5a"
  ]

  doctest Imgix

  describe "sign/3" do
    test "signs as imgix documents" do
      for url <- @documented_urls do
        assert Imgix.sign(unsigned(url), ["FOO123bar"]) == url
      end
    end

    test "signs as imgix's SDK does" do
      for url <- @sdk_urls do
        assert Imgix.sign(unsigned(url), ["t"]) == url
      end
    end

    test "signs the expiry as a parameter before the signature" do
      url = Imgix.sign("/cat.jpg?w=200", ["k"], expires_at: 1_800_000_000)

      assert url == Imgix.sign("/cat.jpg?w=200&expires=1800000000", ["k"])
      assert url =~ ~r/^\/cat\.jpg\?w=200&expires=1800000000&s=[0-9a-f]{32}$/
      assert Imgix.sign("/cat.jpg?w=200", ["k"], expires_at: ~U[2027-01-15 08:00:00Z]) == url
    end

    test "uses the first key when several are given" do
      assert Imgix.sign("/cat.jpg", ["k1", "k2"]) == Imgix.sign("/cat.jpg", ["k1"])
      refute Imgix.sign("/cat.jpg", ["k1"]) == Imgix.sign("/cat.jpg", ["k2"])
    end
  end

  defp unsigned(url) do
    String.replace(url, ~r/[?&]s=[0-9a-f]{32}$/, "")
  end
end
