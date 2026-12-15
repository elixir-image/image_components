defmodule Image.Components.Style do
  @moduledoc false

  # Applies the CSS a component needs to its root element in a way a
  # strict Content-Security-Policy accepts. With a nonce, the rules go
  # in a `<style nonce>` element under a class derived from them, and
  # the class is added to the element; a policy that closes
  # `style-src-attr` still applies them. Without a nonce they go in
  # the element's `style` attribute. The caller's own `class` and
  # `style` are kept either way.
  #
  # Every rule passed in must already be safe to place inside CSS:
  # callers build rules only from validated values. HEEx escapes
  # `&`, `<`, `>`, `"` and `'` in the `<style>` text and a browser does
  # not decode them there, so no rule or selector may use those
  # characters (hence a descendant selector, not `>`).

  @doc false
  @spec attributes(map(), String.t() | nil, term(), String.t(), String.t() | nil) :: %{
          css: String.t() | nil,
          nonce: String.t() | nil,
          rest: map(),
          child_style: String.t() | nil
        }
  def attributes(rest, rules, nonce, class_prefix, child_rules \\ nil) do
    nonce = valid_nonce(nonce)
    base = %{class: rest[:class], style: rest[:style], css: nil, child_style: nil}
    applied = apply_rules(base, rules, child_rules, nonce, class_prefix)

    attributes =
      rest
      |> Map.drop([:class, :style])
      |> put_present(:class, applied.class)
      |> put_present(:style, applied.style)

    %{css: applied.css, nonce: nonce, rest: attributes, child_style: applied.child_style}
  end

  defp apply_rules(base, nil, _child_rules, _nonce, _class_prefix) do
    base
  end

  defp apply_rules(base, rules, child_rules, nil, _class_prefix) do
    %{base | style: join_styles(rules, base.style), child_style: child_rules}
  end

  defp apply_rules(base, rules, child_rules, _nonce, class_prefix) do
    class = class_prefix <> digest(rules, child_rules)

    %{
      base
      | css: ".#{class}{#{rules}}" <> child_css(class, child_rules),
        class: [class | List.wrap(base.class)]
    }
  end

  defp child_css(_class, nil) do
    ""
  end

  defp child_css(class, child_rules) do
    ".#{class} img{#{child_rules}}"
  end

  defp digest(rules, child_rules) do
    :sha256
    |> :crypto.hash([rules, "|", child_rules || ""])
    |> Base.encode16(case: :lower)
    |> binary_part(0, 16)
  end

  defp valid_nonce(nonce) when is_binary(nonce) and byte_size(nonce) > 0 do
    if String.valid?(nonce) do
      nonce
    end
  end

  defp valid_nonce(_nonce) do
    nil
  end

  # LiveView renders `style={nil}` as `style=""`, which a strict
  # Content-Security-Policy still reports, so absent values are left
  # out of the attribute map rather than set to `nil`.
  defp put_present(attributes, _key, nil) do
    attributes
  end

  defp put_present(attributes, key, value) do
    Map.put(attributes, key, value)
  end

  defp join_styles(rules, style) when is_binary(style) and style != "" do
    rules <> ";" <> style
  end

  defp join_styles(rules, _style) do
    rules
  end
end
