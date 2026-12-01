defmodule WikitextEx.Template do
  @moduledoc false
  # A template as MediaWiki reads it: the page its name is matched to, and its
  # parameters by name. `WikitextEx.AST` documents both.

  import WikitextEx.Text, only: [trim_leading: 1, trim_trailing: 1]

  alias WikitextEx.AST
  alias WikitextEx.Entities

  # A title's spaces are its own, and not the tree's whitespace
  # (`WikitextEx.Text`): the underscore is one, and a line break is none.
  defguardp title_space?(char)
            when char in [?\s, ?_, 0xA0, 0x1680, 0x180E, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000] or
                   char in 0x2000..0x200A

  # The marks that set a text's direction, which a title leaves out.
  defguardp direction_mark?(char) when char in [0x200E, 0x200F] or char in 0x202A..0x202E

  # The characters MediaWiki keeps out of titles, U+FFFD among them.
  defguardp illegal?(char)
            when char < 0x20 or char in [?<, ?>, ?[, ?], ?{, ?}, ?|, 0x7F, 0xFFFD]

  # MediaWiki strips these from a named parameter: fewer than are whitespace to
  # the tree, and a no-break space is not among them.
  defguardp stripped?(byte) when byte in [?\s, ?\t, ?\n, ?\r, ?\v, 0]

  @doc "The title of the template the written `name` names, or `name` when it names none."
  @spec name(String.t(), keyword()) :: String.t()
  def name(name, opts) do
    with {:ok, transcluded} <-
           name
           |> without_comments()
           |> transcluded(),
         {:ok, title} <- title(transcluded) do
      capitalized(title, Keyword.get(opts, :capital_links, true))
    else
      :error -> name
    end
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

  # Of `safesubst:` and `subst:` the first is read: `safesubst:` transcludes
  # the template named after it, and `subst:` names none.
  defp transcluded(name) do
    name
    |> String.split(":", parts: 2)
    |> unsubstituted(name)
  end

  defp unsubstituted([word, template], name) do
    case String.downcase(word) do
      "safesubst" -> {:ok, template}
      "subst" -> :error
      _namespace -> {:ok, name}
    end
  end

  defp unsubstituted([_name], name), do: {:ok, name}

  defp title(name) do
    title =
      name
      |> decoded()
      |> without_fragment()
      |> words()
      |> Enum.join(" ")
      |> without_template_namespace()

    if title?(title), do: {:ok, title}, else: :error
  end

  # A title is no wikitext: a character reference anywhere in it is its
  # character, and one that is no character's is U+FFFD, which no title
  # holds.
  defp decoded(name) do
    if String.contains?(name, "&"),
      do:
        Regex.replace(
          ~r/&(?:#([0-9]+)|#[xX]([0-9A-Fa-f]+)|([A-Za-z0-9]+));/,
          name,
          &character/4
        ),
      else: name
  end

  defp character(_reference, decimal, "", ""),
    do:
      decimal
      |> String.to_integer()
      |> character()

  defp character(_reference, "", hexadecimal, ""),
    do:
      hexadecimal
      |> String.to_integer(16)
      |> character()

  defp character(reference, "", "", name) do
    case Entities.codepoint(name) do
      nil -> reference
      codepoint -> <<codepoint::utf8>>
    end
  end

  defp character(codepoint) when codepoint in 0..0xD7FF or codepoint in 0xE000..0x10FFFF,
    do: <<codepoint::utf8>>

  defp character(_codepoint), do: "\uFFFD"

  defp without_fragment(name) do
    name
    |> String.split("#", parts: 2)
    |> hd()
  end

  # No title is empty, starts with a colon, or holds a character MediaWiki
  # keeps out of titles or what reads as a character reference. A parser
  # function written with `#` has no title before its fragment, and a name a
  # template or an argument is part of holds their braces.
  defp title?(""), do: false
  defp title?(":" <> _page), do: false
  defp title?(title), do: legal?(title) and not reference?(title)

  defp reference?(title),
    do: String.contains?(title, "&") and title =~ ~r/&[A-Za-z0-9\x{80}-\x{10FFFF}]+;/u

  defp legal?(<<char::utf8, _rest::binary>>) when illegal?(char), do: false
  defp legal?(<<_char::utf8, rest::binary>>), do: legal?(rest)
  defp legal?(<<>>), do: true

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

  defp capitalized(title, false), do: title

  # The first letter alone: `String.capitalize/1` lower-cases what follows it.
  defp capitalized(title, true) do
    {letter, rest} = String.next_codepoint(title)
    String.capitalize(letter) <> rest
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
