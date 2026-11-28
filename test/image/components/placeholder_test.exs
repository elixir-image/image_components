defmodule Image.Components.PlaceholderTest do
  use ExUnit.Case, async: true

  alias Image.Components.Placeholder

  doctest Placeholder

  describe "from_image/2" do
    test "is small, longest side :size, and accepted by the components" do
      {:ok, image} = Image.new(400, 200, color: :green)
      {:ok, placeholder} = Placeholder.from_image(image)

      "data:image/webp;base64," <> encoded = placeholder
      {:ok, decoded} = Image.from_binary(Base.decode64!(encoded))

      assert {Image.width(decoded), Image.height(decoded)} == {16, 8}
      assert byte_size(placeholder) < 1_024
    end

    test "returns an error rather than raising on bad input" do
      {:ok, image} = Image.new(10, 10)

      for {source, options} <- [
            {"/no/such/file.jpg", []},
            {"", []},
            {nil, []},
            {:"", []},
            {42, []},
            {image, [size: 0]},
            {image, [size: -1]},
            {image, [size: "16"]},
            {image, :not_a_list}
          ] do
        assert {:error, %Image.Error{}} = Placeholder.from_image(source, options)
      end
    end
  end

  describe "from_blurhash/2" do
    test "has the requested dimensions" do
      {:ok, placeholder} =
        Placeholder.from_blurhash("LEHV6nWB2yk8pyo0adR*.7kCMdnj", width: 24, height: 16)

      "data:image/webp;base64," <> encoded = placeholder
      {:ok, decoded} = Image.from_binary(Base.decode64!(encoded))

      assert {Image.width(decoded), Image.height(decoded)} == {24, 16}
    end

    # `Image.Blurhash.decode/3` (image 0.67.0, and image main at
    # 7a8f6e7) returns a bare `{:error, :unexpected_end}` for an empty
    # or one-character hash, against its `@spec`. Tighten this to
    # `%Image.Error{}` once image fixes it.
    test "returns an error rather than raising on a truncated hash" do
      for blurhash <- ["", "L"] do
        assert {:error, _reason} = Placeholder.from_blurhash(blurhash)
      end
    end

    test "returns an error rather than raising on bad input" do
      for {blurhash, options} <- [
            {"nonsense", []},
            {String.duplicate("L", 10_000), []},
            {nil, []},
            {:"", []},
            {"LEHV6nWB2yk8pyo0adR*.7kCMdnj", [width: 0]},
            {"LEHV6nWB2yk8pyo0adR*.7kCMdnj", [height: :tall]},
            {"LEHV6nWB2yk8pyo0adR*.7kCMdnj", :not_a_list}
          ] do
        assert {:error, %Image.Error{}} = Placeholder.from_blurhash(blurhash, options)
      end
    end
  end
end
