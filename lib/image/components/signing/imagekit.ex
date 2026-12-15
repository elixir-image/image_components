defmodule Image.Components.Signing.ImageKit do
  @moduledoc """
  ImageKit URL signing, as
  [ImageKit specifies it](https://imagekit.io/docs/media-delivery-basic-security#signed-urls).

  The signature is the HMAC-SHA1, in lowercase hex and keyed with the
  account's private key, of the URL after its URL endpoint, followed
  directly by the expiry in unix seconds. It is appended as `ik-s=<hex>`,
  after `ik-t=<expiry>`. A URL that does not expire is signed with the
  expiry `9999999999`, as ImageKit's own SDKs do, and has no `ik-t`.

  An expiry is always written with 10 digits. Nothing separates it from
  the URL in what is signed, so with fewer a digit could be moved from
  the end of a signed URL to the front of its expiry, which would extend
  it without the key.

  """

  @signature_param "ik-s"
  @expiry_param "ik-t"

  # The expiry ImageKit assumes for a signed URL with no `ik-t`, which is
  # also the last one with 10 digits.
  @no_expiry 9_999_999_999
  @expiry_digits 10

  @doc """
  Signs `path_with_query` with the first key in `keys`.

  ### Arguments

  * `path_with_query` is the ImageKit request path, optionally
    with an existing query string.

  * `keys` is a non-empty list of ImageKit private API keys. The
    first is used.

  ### Options

  * `:expires_at` — `DateTime` or unix-seconds. Adds an
    `ik-t=<unix>` parameter; ImageKit refuses the URL after that
    time. It is written with 10 digits: a time before September 2001
    has leading zeros, and one after `9999999999` is written as that.

  * `:endpoint` — the path of the URL endpoint, which is not signed,
    such as `"/demo"` for `https://ik.imagekit.io/demo`, or `""` for
    a custom domain. Defaults to the path's first segment, or to `""`
    when that is the transformation (`tr:…`).

  ### Returns

  * The path with `?ik-s=<hex>` appended, or `?ik-t=<unix>&ik-s=<hex>`
    with an expiry.

  ### Examples

      iex> Image.Components.Signing.ImageKit.sign("/demo/cat.jpg", ["k"], expires_at: 1_900_000_000)
      "/demo/cat.jpg?ik-t=1900000000&ik-s=096766c8ee23c014ec7423915c30c8ead1c0d760"

      iex> Image.Components.Signing.ImageKit.sign("/demo/tr:w-200/cat.jpg", ["k"])
      "/demo/tr:w-200/cat.jpg?ik-s=3b6e1d43a6aa706d166338f25333e7137ffdf215"

  """
  @spec sign(String.t(), [String.t(), ...], keyword()) :: String.t()
  def sign(path_with_query, [primary_key | _] = _keys, options \\ [])
      when is_binary(path_with_query) and is_binary(primary_key) do
    expiry = expiry(Keyword.get(options, :expires_at))
    endpoint = endpoint(path_with_query, Keyword.get(options, :endpoint))

    to_sign =
      path_with_query
      |> String.replace_prefix(endpoint, "")
      |> String.replace_prefix("/", "")

    signature = hmac(primary_key, "#{to_sign}#{expiry || @no_expiry}")

    path_with_query
    |> append_expiry(expiry)
    |> append_query("#{@signature_param}=#{signature}")
  end

  defp expiry(nil) do
    nil
  end

  defp expiry(%DateTime{} = expires_at) do
    expires_at
    |> DateTime.to_unix()
    |> expiry()
  end

  defp expiry(expires_at) when is_integer(expires_at) do
    expires_at
    |> max(0)
    |> min(@no_expiry)
    |> Integer.to_string()
    |> String.pad_leading(@expiry_digits, "0")
  end

  # An endpoint that does not lead the path is not the one it was built
  # with, so the first segment is taken instead.
  defp endpoint(path, endpoint) when is_binary(endpoint) do
    endpoint = String.trim_trailing(endpoint, "/")

    if String.starts_with?(path, endpoint <> "/") do
      endpoint
    else
      endpoint(path, nil)
    end
  end

  defp endpoint(path, _endpoint) do
    case String.split(path, "/", parts: 3) do
      ["", "tr:" <> _transformation, _source] -> ""
      ["", endpoint, _rest] -> "/" <> endpoint
      _other -> ""
    end
  end

  defp append_expiry(path, nil) do
    path
  end

  defp append_expiry(path, expiry) do
    append_query(path, "#{@expiry_param}=#{expiry}")
  end

  defp append_query(path, param) do
    case String.contains?(path, "?") do
      true -> "#{path}&#{param}"
      false -> "#{path}?#{param}"
    end
  end

  defp hmac(key, payload) when is_binary(key) and is_binary(payload) do
    :hmac
    |> :crypto.mac(:sha, key, payload)
    |> Base.encode16(case: :lower)
  end
end
