defmodule WikitextEx.Template do
  @moduledoc false
  # A template as MediaWiki reads it: the page its name is matched to, and its
  # parameters by name. `WikitextEx.AST` documents both.

  alias WikitextEx.AST
  alias WikitextEx.Text

  @doc "The title of the template the written `name` names, or `name` when it names none."
  @spec name(String.t(), keyword()) :: String.t()
  def name(name, opts) do
    written = without_comments(name)

    if title?(written),
      do: title(written, Keyword.get(opts, :capital_links, true)),
      else: name
  end

  @doc "The values of `params` by name: the last for a name, a named one stripped."
  @spec params([AST.t()]) :: %{String.t() => [AST.t()]}
  def params(params), do: Map.new(params, &param/1)

  defp without_comments(name) do
    ~r/<!--.*?-->/s
    |> Regex.replace(name, "")
    |> Text.trim_leading()
    |> Text.trim_trailing()
  end

  # A parser function, a substitution, a page named with a leading colon and a
  # name a template or an argument is part of are no template's title.
  defp title?(name) do
    not (String.starts_with?(name, ["#", ":"]) or String.contains?(name, "{") or
           name =~ ~r/\A(safe)?subst:/i)
  end

  defp title(name, capital_links?) do
    title =
      name
      |> single_spaces()
      |> without_template_namespace()

    if capital_links?, do: upcase_first(title), else: title
  end

  # A title's spaces are its own, and not the tree's whitespace
  # (`WikitextEx.Text`): the underscore is one, and a line break is none. A run
  # of them is one space, and a title's ends have none.
  defp single_spaces(name) do
    ~r/[ _\x{A0}\x{1680}\x{180E}\x{2000}-\x{200A}\x{2028}\x{2029}\x{202F}\x{205F}\x{3000}]+/u
    |> Regex.replace(name, " ")
    |> String.trim(" ")
  end

  defp without_template_namespace(title), do: Regex.replace(~r/\ATemplate ?: ?/i, title, "")

  defp upcase_first(title) do
    case String.next_codepoint(title) do
      {letter, rest} -> upcase_in_one(letter) <> rest
      nil -> title
    end
  end

  # A letter whose upper case is several characters, as `ß`, stays.
  defp upcase_in_one(letter) do
    case String.upcase(letter) do
      <<_char::utf8>> = upper -> upper
      _several -> letter
    end
  end

  defp param({:param, %{name: name, name_padding: {lead, trail}, named: true}, value}),
    do: {strip(lead <> name <> trail), strip_value(value)}

  defp param({:param, %{name: name}, value}), do: {name, value}

  defp strip_value(nodes) do
    nodes
    |> strip_start(&strip_leading/1)
    |> Enum.reverse()
    |> strip_start(&strip_trailing/1)
    |> Enum.reverse()
  end

  # What a value starts with is in its first text, past any comments.
  defp strip_start([{:comment, _meta, _children} = comment | rest], strip_text),
    do: [comment | strip_start(rest, strip_text)]

  defp strip_start([text | rest], strip_text) when is_binary(text) do
    case strip_text.(text) do
      "" -> strip_start(rest, strip_text)
      stripped -> [stripped | rest]
    end
  end

  defp strip_start(nodes, _strip_text), do: nodes

  defp strip(text) do
    text
    |> strip_leading()
    |> strip_trailing()
  end

  # MediaWiki strips the space, the tab, the line breaks, the vertical tab and
  # the null character from a named parameter: fewer than are whitespace to the
  # tree (`WikitextEx.Text`), and a no-break space is not among them.
  defp strip_leading(text), do: Regex.replace(~r/\A[ \t\n\r\0\x0B]+/, text, "")
  defp strip_trailing(text), do: Regex.replace(~r/[ \t\n\r\0\x0B]+\z/, text, "")
end
