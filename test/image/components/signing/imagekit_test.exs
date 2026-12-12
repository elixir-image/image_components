defmodule Image.Components.Signing.ImageKitTest do
  use ExUnit.Case, async: true

  alias Image.Components.Signing.ImageKit

  # The signed URLs of ImageKit's Node SDK tests, for the private key
  # `dummy-key` and the URL endpoint `https://ik.imagekit.io/demo/`.
  @sdk_urls [
    "/demo/sdk-testing-files/future-search.png?ik-s=32dbbbfc5f945c0403c71b54c38e76896ef2d6b0",
    "/demo/sdk-testing-files/%E0%A4%B9%E0%A4%BF%E0%A4%A8%E0%A5%8D%E0%A4%A6%E0%A5%80.png?ik-s=3fff2f31da1f45e007adcdbe95f88c8c330e743c",
    "/demo/sdk-testing-files/future-search.png?version=1.0&cache=false&ik-s=f2e5a1b8b6a0b03fd63789dfc6413a94acef9fd8",
    "/demo/sdk-testing-files/future-search.png?version=2.0&tr=w-300,h-200&ik-s=601d97a7834b7554f4dabf0d3fc3a219ceeb6b31",
    "/demo/tr:w-300,h-200/sdk-testing-files/future-search.png?version=2.0&ik-s=dd1ee8f83d019bc59fd57a5fc4674a11eb8a3496"
  ]

  doctest ImageKit

  describe "sign/3" do
    test "signs as ImageKit's SDK does" do
      for url <- @sdk_urls do
        unsigned = String.replace(url, ~r/[?&]ik-s=[0-9a-f]{40}$/, "")

        assert ImageKit.sign(unsigned, ["dummy-key"]) == url
        assert ImageKit.sign(unsigned, ["dummy-key"], endpoint: "/demo") == url
      end
    end

    test "signs the URL after the endpoint, then the expiry, as ImageKit documents" do
      url =
        ImageKit.sign("/demo/tr:w-400:rotate-91/sample/testing-file.jpg", ["k"],
          expires_at: 1_900_000_000
        )

      signature =
        :hmac
        |> :crypto.mac(:sha, "k", "tr:w-400:rotate-91/sample/testing-file.jpg1900000000")
        |> Base.encode16(case: :lower)

      assert url ==
               "/demo/tr:w-400:rotate-91/sample/testing-file.jpg?ik-t=1900000000&ik-s=#{signature}"
    end

    test "a DateTime is its unix seconds" do
      assert ImageKit.sign("/demo/cat.jpg?v=1", ["k"], expires_at: ~U[2030-03-17 17:46:40Z]) ==
               ImageKit.sign("/demo/cat.jpg?v=1", ["k"], expires_at: 1_900_000_000)
    end

    test "an expiry always has 10 digits, so none can be moved from the URL into it" do
      for {expires_at, written} <- [
            {-5, "0000000000"},
            {0, "0000000000"},
            {1000, "0000001000"},
            {~U[1970-01-01 00:00:10Z], "0000000010"},
            {999_999_999, "0999999999"},
            {1_000_000_000, "1000000000"},
            {9_999_999_999, "9999999999"},
            {10_000_000_000, "9999999999"},
            {~U[2300-01-01 00:00:00Z], "9999999999"},
            {10 ** 400, "9999999999"}
          ] do
        signature =
          :hmac
          |> :crypto.mac(:sha, "k", "cat1.jpg?v=1" <> written)
          |> Base.encode16(case: :lower)

        assert ImageKit.sign("/demo/cat1.jpg?v=1", ["k"], expires_at: expires_at) ==
                 "/demo/cat1.jpg?v=1&ik-t=#{written}&ik-s=#{signature}"
      end
    end

    test "the endpoint is not signed, however long it is" do
      [signature] = signature(ImageKit.sign("/demo/tr:w-200/cat.jpg", ["k"]))

      for {path, options} <- [
            {"/img/demo/tr:w-200/cat.jpg", [endpoint: "/img/demo"]},
            {"/demo/site/tr:w-200/cat.jpg", [endpoint: "/demo/site/"]},
            {"/tr:w-200/cat.jpg", [endpoint: ""]},
            {"/tr:w-200/cat.jpg", []},
            {"/other/tr:w-200/cat.jpg", [endpoint: "/demo"]}
          ] do
        assert signature(ImageKit.sign(path, ["k"], options)) == [signature]
      end
    end

    test "uses the first key when several are given" do
      assert ImageKit.sign("/demo/x.jpg", ["k1", "k2"]) == ImageKit.sign("/demo/x.jpg", ["k1"])
      refute ImageKit.sign("/demo/x.jpg", ["k1"]) == ImageKit.sign("/demo/x.jpg", ["k2"])
    end
  end

  defp signature(url) do
    Regex.run(~r/ik-s=([0-9a-f]{40})$/, url, capture: :all_but_first)
  end
end
