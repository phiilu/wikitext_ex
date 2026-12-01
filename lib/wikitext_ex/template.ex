defmodule WikitextEx.Template do
  @moduledoc false
  # A template as MediaWiki reads it: the page its name is matched to, and its
  # parameters by name. `WikitextEx.AST` documents both.

  import WikitextEx.Text, only: [trim_leading: 1, trim_trailing: 1]

  alias WikitextEx.AST

  # A title's spaces are its own, and not the tree's whitespace
  # (`WikitextEx.Text`): the underscore is one, and a line break is none.
  defguardp title_space?(char)
            when char in [?\s, ?_, 0xA0, 0x1680, 0x180E, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000] or
                   char in 0x2000..0x200A

  # The marks that set a text's direction, which a title leaves out.
  defguardp direction_mark?(char) when char in [0x200E, 0x200F] or char in 0x202A..0x202E

  # MediaWiki strips these from a named parameter: fewer than are whitespace to
  # the tree, and a no-break space is not among them.
  defguardp stripped?(byte) when byte in [?\s, ?\t, ?\n, ?\r, ?\v, 0]

  @doc "The title of the template the written `name` names, or `name` when it names none."
  @spec name(String.t(), keyword()) :: String.t()
  def name(name, opts) do
    written =
      name
      |> without_comments()
      |> transcluded()

    if title?(written),
      do: title(written, Keyword.get(opts, :capital_links, true)),
      else: name
  end

  @doc "The values of `params` by name: the last for a name, a named one stripped."
  @spec params([AST.t()]) :: %{String.t() => [AST.t()]}
  def params(params), do: Map.new(params, &param/1)

  defp without_comments(name) do
    if String.contains?(name, "<!--"),
      do:
        name
        |> comments_removed()
        |> trim_leading()
        |> trim_trailing(),
      else: name
  end

  defp comments_removed(text), do: Regex.replace(~r/<!--.*?-->/s, text, "")

  # `safesubst:` before a name transcludes the template it names.
  defp transcluded(<<prefix::binary-size(10), template::binary>> = name) do
    if String.downcase(prefix) == "safesubst:", do: template, else: name
  end

  defp transcluded(name), do: name

  # A parser function, a substitution, a page named with a leading colon and a
  # name a template or an argument is part of are no template's title.
  defp title?(<<first, _rest::binary>>) when first in [?#, ?:], do: false
  defp title?(name), do: not (String.contains?(name, "{") or substitution?(name))

  defp substitution?(<<prefix::binary-size(6), _template::binary>>),
    do: String.downcase(prefix) == "subst:"

  defp substitution?(_name), do: false

  defp title(name, capital_links?) do
    title =
      name
      |> decoded()
      |> without_fragment()
      |> words()
      |> Enum.join(" ")
      |> without_template_namespace()

    if capital_links?, do: capitalize_first(title), else: title
  end

  # A character reference in a name stands for its character, which the tree
  # of the name has.
  defp decoded(name) do
    if String.contains?(name, "&"),
      do:
        name
        |> WikitextEx.parse!(skip_style_tags: true)
        |> Enum.map_join(&written/1),
      else: name
  end

  defp written({:entity, %{char: char}, _children}), do: char
  defp written(node), do: WikitextEx.to_wikitext([node])

  defp without_fragment(name) do
    name
    |> String.split("#", parts: 2)
    |> hd()
  end

  # What a title's spaces separate: a run of them is one space, and its ends
  # have none.
  defp words(name), do: words(name, "", [])

  defp words(<<char::utf8, rest::binary>>, word, words) when title_space?(char),
    do: words(rest, "", ended(word, words))

  defp words(<<char::utf8, rest::binary>>, word, words) when direction_mark?(char),
    do: words(rest, word, words)

  defp words(<<char::utf8, rest::binary>>, word, words),
    do: words(rest, <<word::binary, char::utf8>>, words)

  defp words(<<>>, word, words) do
    word
    |> ended(words)
    |> Enum.reverse()
  end

  defp ended("", words), do: words
  defp ended(word, words), do: [word | words]

  defp without_template_namespace(title) do
    if String.contains?(title, ":"),
      do: Regex.replace(~r/\ATemplate ?: ?/i, title, ""),
      else: title
  end

  # The first letter alone: `String.capitalize/1` lower-cases what follows it.
  defp capitalize_first(title) do
    case String.next_codepoint(title) do
      {letter, rest} -> String.capitalize(letter) <> rest
      nil -> title
    end
  end

  defp param({:param, %{name: name, name_padding: {lead, trail}, named: true}, value}),
    do: {param_name(lead, name, trail), strip_value(value)}

  defp param({:param, %{name: name}, value}), do: {name, value}

  # The tree's whitespace is what a name's padding holds, so what is not
  # stripped of it is the name's.
  defp param_name(lead, name, trail) do
    if String.contains?(name, "<!--"),
      do:
        (lead <> name <> trail)
        |> comments_removed()
        |> strip_leading()
        |> strip_trailing(),
      else: strip_leading(lead) <> name <> strip_trailing(trail)
  end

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

  defp strip_leading(<<byte, rest::binary>>) when stripped?(byte), do: strip_leading(rest)
  defp strip_leading(text), do: text

  defp strip_trailing(""), do: ""

  defp strip_trailing(text) do
    kept = byte_size(text) - 1

    case text do
      <<rest::binary-size(^kept), byte>> when stripped?(byte) -> strip_trailing(rest)
      _unstripped -> text
    end
  end
end
