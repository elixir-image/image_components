defmodule Image.Components.Placeholder do
  @moduledoc """
  Builds the low-quality placeholders that `Image.Components.image/1`
  and `Image.Components.picture/1` show behind an image while it
  loads.

  A placeholder is a tiny image (16 pixels on its longer side by
  default) encoded as a `data:image/webp;base64,…` URI, a few hundred
  bytes long. The browser scales it up to the `<img>`'s size, which
  blurs it. Pass it to the components' `placeholder` attribute.

  Build placeholders once, when an image is uploaded, and store them
  with the image's other metadata: both functions decode or resize an
  image, which does not belong on a render path.

  * `from_image/2` builds one from an image or a path to one.

  * `from_blurhash/2` builds one from a stored
    [BlurHash](https://blurha.sh) string, through `Image.Blurhash`.

  ### Examples

      iex> {:ok, image} = Image.new(400, 200, color: :red)
      iex> {:ok, placeholder} = Image.Components.Placeholder.from_image(image)
      iex> String.starts_with?(placeholder, "data:image/webp;base64,")
      true

  """

  alias Vix.Vips.Image, as: Vimage

  @default_size 16
  @default_blurhash_size 32
  @data_uri_prefix "data:image/webp;base64,"

  @doc """
  Builds a placeholder data URI from an image.

  ### Arguments

  * `image` is a `t:Vix.Vips.Image.t/0` or the path to an image file.

  * `options` is a keyword list of options.

  ### Options

  * `:size` is the length in pixels of the placeholder's longer side.
    The default is `#{@default_size}`.

  ### Returns

  * `{:ok, data_uri}` where `data_uri` is a
    `data:image/webp;base64,…` string, or

  * `{:error, %Image.Error{}}` when the image cannot be opened or
    resized, or an argument is not one described above.

  ### Examples

      iex> {:ok, image} = Image.new(400, 200, color: :blue)
      iex> {:ok, placeholder} = Image.Components.Placeholder.from_image(image, size: 8)
      iex> String.starts_with?(placeholder, "data:image/webp;base64,")
      true

      iex> {:error, %Image.Error{reason: :invalid_size}} =
      ...>   Image.Components.Placeholder.from_image("/cat.jpg", size: 0)

  """
  @spec from_image(Vimage.t() | Path.t(), keyword()) ::
          {:ok, String.t()} | {:error, Image.Error.t()}
  def from_image(image, options \\ [])

  def from_image(image, options)
      when (is_struct(image, Vimage) or is_binary(image)) and is_list(options) do
    with {:ok, size} <- size_option(options, :size, @default_size),
         {:ok, thumbnail} <- Image.thumbnail(image, size) do
      encode(thumbnail)
    end
  end

  def from_image(image, _options) do
    {:error, error(:invalid_image, "Expected an image or a path to one", image)}
  end

  @doc """
  Builds a placeholder data URI from a BlurHash string.

  A BlurHash does not record the image's shape, so give the
  placeholder the image's aspect ratio with `:width` and `:height`.

  ### Arguments

  * `blurhash` is a BlurHash string, as `Image.Blurhash.encode/2`
    returns.

  * `options` is a keyword list of options.

  ### Options

  * `:width` is the placeholder's width in pixels. The default is
    `#{@default_blurhash_size}`.

  * `:height` is the placeholder's height in pixels. The default is
    `#{@default_blurhash_size}`.

  ### Returns

  * `{:ok, data_uri}` where `data_uri` is a
    `data:image/webp;base64,…` string, or

  * `{:error, reason}` when `blurhash` is not a valid BlurHash or an
    option is not one described above. `reason` is an
    `%Image.Error{}`, except that `Image.Blurhash.decode/3` currently
    returns the bare atom `:unexpected_end` for a truncated hash.

  ### Examples

      iex> {:ok, placeholder} =
      ...>   Image.Components.Placeholder.from_blurhash("LEHV6nWB2yk8pyo0adR*.7kCMdnj", width: 32, height: 20)
      iex> String.starts_with?(placeholder, "data:image/webp;base64,")
      true

      iex> {:error, %Image.Error{}} = Image.Components.Placeholder.from_blurhash("nonsense")

  """
  @spec from_blurhash(String.t(), keyword()) ::
          {:ok, String.t()} | {:error, Image.Error.t() | atom()}
  def from_blurhash(blurhash, options \\ [])

  def from_blurhash(blurhash, options) when is_binary(blurhash) and is_list(options) do
    with {:ok, width} <- size_option(options, :width, @default_blurhash_size),
         {:ok, height} <- size_option(options, :height, @default_blurhash_size),
         {:ok, image} <- Image.Blurhash.decode(blurhash, width, height) do
      encode(image)
    end
  end

  def from_blurhash(blurhash, _options) do
    {:error, error(:invalid_blurhash, "Expected a BlurHash string", blurhash)}
  end

  defp size_option(options, key, default) do
    case Keyword.get(options, key, default) do
      size when is_integer(size) and size > 0 ->
        {:ok, size}

      other ->
        {:error, error(:invalid_size, "#{inspect(key)} must be a positive integer", other)}
    end
  end

  defp encode(image) do
    with {:ok, binary} <- Image.write(image, :memory, suffix: ".webp", quality: 50) do
      {:ok, @data_uri_prefix <> Base.encode64(binary)}
    end
  end

  defp error(reason, message, value) do
    Image.Error.exception(reason: reason, message: message, value: value)
  end
end
