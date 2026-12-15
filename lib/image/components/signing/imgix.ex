defmodule Image.Components.Signing.Imgix do
  @moduledoc """
  imgix URL signing, as
  [imgix specifies it](https://github.com/imgix/imgix-blueprint#securing-urls)
  for a source with secure URLs.

  The signature is the MD5 digest, in lowercase hex, of the source's
  secure URL token followed by the path and query as they stand in the
  URL. It is appended as the last parameter, `?s=<hex>`, or `&s=<hex>`
  after a query.
  """

  @signature_param "s"
  @expiry_param "expires"

  @doc """
  Signs `path_with_query` with the first key in `keys`.

  ### Arguments

  * `path_with_query` is the imgix request path, optionally with
    an existing query string.

  * `keys` is a non-empty list of secure URL tokens. The first is
    used.

  ### Options

  * `:expires_at` — `DateTime` or unix-seconds. Adds an
    `expires=<unix>` parameter, which is signed with the rest of the
    query; imgix refuses the URL after that time.

  ### Returns

  * The path with `?s=<hex>` (and optional `?expires=…`) appended.

  ### Example

      iex> Image.Components.Signing.Imgix.sign("/users/1.png?w=400&h=300", ["FOO123bar"])
      "/users/1.png?w=400&h=300&s=c7b86f666a832434dd38577e38cf86d1"

  """
  @spec sign(String.t(), [String.t(), ...], keyword()) :: String.t()
  def sign(path_with_query, [primary_key | _] = _keys, options \\ [])
      when is_binary(path_with_query) and is_binary(primary_key) do
    base =
      case encode_expiry(Keyword.get(options, :expires_at)) do
        nil -> path_with_query
        param -> append_query(path_with_query, param)
      end

    signature = digest(primary_key, base)
    append_query(base, "#{@signature_param}=#{signature}")
  end

  defp encode_expiry(nil) do
    nil
  end

  defp encode_expiry(value) when is_integer(value) do
    "#{@expiry_param}=#{value}"
  end

  defp encode_expiry(%DateTime{} = dt) do
    "#{@expiry_param}=#{DateTime.to_unix(dt)}"
  end

  defp append_query(path, param) do
    case String.contains?(path, "?") do
      true -> "#{path}&#{param}"
      false -> "#{path}?#{param}"
    end
  end

  defp digest(token, payload) do
    :md5
    |> :crypto.hash(token <> payload)
    |> Base.encode16(case: :lower)
  end
end
