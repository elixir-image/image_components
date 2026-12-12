defmodule Image.Components.Signing.Cloudinary do
  @moduledoc """
  Cloudinary URL signing, as
  [Cloudinary specifies it](https://cloudinary.com/documentation/delivery_url_signatures).

  The signature is the SHA-256 digest of the transformation and source
  followed by the API secret, in URL-safe base64 cut to 32 characters:
  the long signature of Cloudinary's own SDKs (`long_url_signature`). It
  is inserted as `s--<signature>--` between the delivery type (`upload`)
  and the first transformation.

  A version (`v1234`) before the source is not signed, and neither is a
  query. The source is signed, and written, escaped as the SDKs escape
  it, so `cat@2x.png` becomes `cat%402x.png`.
  """

  @digest_length 32

  @resource_types ~w(image video raw)
  @delivery_types ~w(upload private authenticated fetch facebook twitter gravatar youtube
                     hulu vimeo animoto worldstarhiphop dailymotion list multi text sprite
                     asset)

  # The parameters a transformation component is made of, each written
  # `<name>_<value>`, by which a component is told from the source.
  @parameters ~w(a ac af ar b bl bo br c co cs d dl dn dpr du e eo f fl fn fps g h if ki l o p
                 pg q r so sp t u vc vs w x y z)

  @doc """
  Signs a Cloudinary path with the first key in `keys`.

  ### Arguments

  * `path` is the path of a Cloudinary URL **without** an
    `s--<sig>--` segment.

  * `keys` is a non-empty list of API secrets. The first is used.

  ### Options

  * `:expires_at` — unused. A Cloudinary delivery signature has no
    expiry.

  ### Returns

  * The path with `s--<signature>--/` inserted between the delivery
    type and the transformation.

  ### Example

      iex> Image.Components.Signing.Cloudinary.sign("/demo/image/upload/sample.jpg", ["b"])
      "/demo/image/upload/s--2hbrSMPOjj5BJ4xV7SgFbRDevFaQNUFf--/sample.jpg"

  """
  @spec sign(String.t(), [String.t(), ...], keyword()) :: String.t()
  def sign(path, [primary_key | _] = _keys, _options \\ [])
      when is_binary(path) and is_binary(primary_key) do
    {signed_path, query} = split_query(path)
    {prefix, segments} = split_at_delivery(signed_path)
    {transformation, rest} = Enum.split_while(segments, &transformation?/1)
    {version, source} = split_version(rest)
    source = Enum.map(source, &escape/1)
    signature = compute_signature(Enum.join(transformation ++ source, "/"), primary_key)

    Enum.join(prefix ++ ["s--#{signature}--"] ++ transformation ++ version ++ source, "/") <>
      query
  end

  defp split_query(path) do
    case String.split(path, "?", parts: 2) do
      [signed_path, query] -> {signed_path, "?" <> query}
      [signed_path] -> {signed_path, ""}
    end
  end

  # The segments up to the delivery type, and those after it. What comes
  # before the resource type is the account, and any path in front of it.
  # A path with no resource and delivery type is signed as a whole.
  defp split_at_delivery(path) do
    segments = String.split(path, "/")
    delivery = delivery_index(segments, 0)

    if is_nil(delivery) do
      {[""], List.delete_at(segments, 0)}
    else
      Enum.split(segments, delivery + 1)
    end
  end

  defp delivery_index([resource_type, delivery_type | _rest], index)
       when resource_type in @resource_types and delivery_type in @delivery_types do
    index + 1
  end

  defp delivery_index([_segment | rest], index) do
    delivery_index(rest, index + 1)
  end

  defp delivery_index([], _index) do
    nil
  end

  # A user-defined variable (`$width_100`) starts a component too.
  defp transformation?("$" <> _variable) do
    true
  end

  defp transformation?(segment) do
    case String.split(segment, "_", parts: 2) do
      [parameter, _value] -> parameter in @parameters
      [_source] -> false
    end
  end

  defp split_version([segment, next | rest]) do
    if segment =~ ~r/\Av\d+\z/ do
      {[segment], [next | rest]}
    else
      {[], [segment, next | rest]}
    end
  end

  defp split_version(source) do
    {[], source}
  end

  # As `encodeURIComponent/1` of the decoded source with `:` kept, which is
  # what the SDKs write and sign.
  defp escape(segment) do
    ~r/%(?![0-9A-Fa-f]{2})/
    |> Regex.replace(segment, "%25")
    |> URI.decode()
    |> URI.encode(&(URI.char_unreserved?(&1) or &1 in ~c"!*'():/"))
  end

  defp compute_signature(to_sign, secret) do
    :sha256
    |> :crypto.hash(to_sign <> secret)
    |> Base.url_encode64(padding: false)
    |> String.slice(0, @digest_length)
  end
end
