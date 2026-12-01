defmodule WikitextEx.ASTTest do
  use ExUnit.Case, async: true

  alias WikitextEx.AST

  doctest AST

  @page "{{Infobox mountain|name={{lang|de|Großglockner}}}} and ''{{convert|3798|m}}''"

  describe "prewalk/3" do
    test "visits every node before its children, template parameters included" do
      {_nodes, names} =
        @page
        |> WikitextEx.parse!()
        |> AST.prewalk([], fn
          {:template, %{name: name}, _params} = node, names -> {node, [name | names]}
          node, names -> {node, names}
        end)

      assert Enum.reverse(names) == ["Infobox mountain", "lang", "convert"]
    end
  end

  describe "postwalk/2" do
    test "rewrites nodes after their children" do
      nodes =
        "''[[Main Page]]''"
        |> WikitextEx.parse!()
        |> AST.postwalk(fn
          {:link, %{target: target}, _text} -> target
          node -> node
        end)

      assert nodes == [{:italic, %{}, ["Main Page"]}]
    end
  end

  test "Macro.prewalk/3 walks the tree as well" do
    {_nodes, count} =
      @page
      |> WikitextEx.parse!()
      |> Macro.prewalk(0, fn
        {:template, _meta, _params} = node, count -> {node, count + 1}
        node, count -> {node, count}
      end)

    assert count == 3
  end

  describe "filter/2" do
    test "finds nodes anywhere in the tree, in document order" do
      templates =
        @page
        |> WikitextEx.parse!()
        |> AST.filter(&match?({:template, _meta, _params}, &1))

      assert Enum.map(templates, fn {:template, %{name: name}, _params} -> name end) ==
               ["Infobox mountain", "lang", "convert"]
    end
  end

  describe "text/1" do
    test "is what a reader sees: link text, entities as characters, no templates or comments" do
      nodes =
        WikitextEx.parse!(
          "'''[[Rupicapra rupicapra|Chamois]]''' &amp; {{lang|de|Gämse}}<!-- note --> [http://x.org site]"
        )

      assert AST.text(nodes) == "Chamois &  site"
    end

    test "is a link's target when it has no text" do
      assert "[[Großglockner]] [[Category:Mountains of Austria]]"
             |> WikitextEx.parse!()
             |> AST.text() ==
               "Großglockner Category:Mountains of Austria"
    end
  end

  describe "template_name/2" do
    test "is the name with underscores as spaces and its first letter a capital" do
      [template] = WikitextEx.parse!("{{ infobox_mountain |name=Großglockner}}")

      assert AST.template_name(template) == "Infobox mountain"
    end

    test "has one space for a run of spaces and underscores, and none at its ends" do
      [template] = WikitextEx.parse!("{{_infobox _\u00A0_mountain_}}")

      assert AST.template_name(template) == "Infobox mountain"
    end

    test "is the same for a name written with the Template namespace" do
      names =
        "{{Template:infobox mountain}}{{ template : Infobox_mountain }}"
        |> WikitextEx.parse!()
        |> Enum.map(&AST.template_name/1)

      assert names == ["Infobox mountain", "Infobox mountain"]
    end

    test "leaves a comment in the name out" do
      [template] =
        WikitextEx.parse!("{{infobox mountain\n<!-- see the documentation -->\n|name=x}}")

      assert AST.template_name(template) == "Infobox mountain"
    end

    test "has a capital for a first letter outside ASCII" do
      [template] = WikitextEx.parse!("{{österreich}}")

      assert AST.template_name(template) == "Österreich"
    end

    test "has its first letter in title case, which is several characters for some" do
      names =
        "{{ǆungla}}{{ﬁsh}}{{ßeta}}"
        |> WikitextEx.parse!()
        |> Enum.map(&AST.template_name/1)

      assert names == ["ǅungla", "Fish", "Sseta"]
    end

    test "is the name of the template that safesubst: transcludes" do
      names =
        "{{safesubst:convert_to|3798|m}}{{SAFESUBST: convert_to|3798|m}}"
        |> WikitextEx.parse!()
        |> Enum.map(&AST.template_name/1)

      assert names == ["Convert to", "Convert to"]
    end

    test "reads one of safesubst: and subst:, the next being the name's" do
      names =
        "{{safesubst:subst:convert}}{{safesubst:safesubst:convert}}{{&#115;ubst:convert}}"
        |> WikitextEx.parse!()
        |> Enum.map(&AST.template_name/1)

      assert names == ["Subst:convert", "Safesubst:convert", "Subst:convert"]
    end

    test "has a character reference as its character" do
      names =
        "{{convert&#32;to}}{{AT&amp;T}}{{convert&#X5F;to}}{{http://a&amp;b}}"
        |> WikitextEx.parse!()
        |> Enum.map(&AST.template_name/1)

      assert names == ["Convert to", "AT&T", "Convert to", "Http://a&b"]
    end

    test "leaves a direction mark out" do
      [template] = WikitextEx.parse!("{{convert to\u200E|3798|m}}")

      assert AST.template_name(template) == "Convert to"
    end

    test "leaves a fragment out" do
      [template] = WikitextEx.parse!("{{convert_to#metric|3798|m}}")

      assert AST.template_name(template) == "Convert to"
    end

    test "keeps the first letter for a wiki without capital links" do
      [template] = WikitextEx.parse!("{{infobox_mountain}}")

      assert AST.template_name(template, capital_links: false) == "infobox mountain"
    end

    test "is as written for a name that is no template's title" do
      names =
        "{{#if: a_b | c}}{{Subst:convert_to}}{{safesubst:#if: a_b | c}}{{:main_page}}{{ {{{1}}}_box }}"
        |> WikitextEx.parse!()
        |> Enum.map(&AST.template_name/1)

      assert names == [
               "#if: a_b",
               "Subst:convert_to",
               "safesubst:#if: a_b",
               ":main_page",
               "{{{1}}}_box"
             ]
    end

    test "is as written when it leaves no title" do
      written = ["_#metric", "Template:#metric", "safesubst:", "\u200E", "&#35;if:a"]

      assert names(written) == written
    end

    test "is as written with a character no title holds" do
      written = [
        "a\tb",
        "a&#124;b",
        "&#123;a",
        "a&#125;",
        "a&#91;b",
        "a&#93;b",
        "&lt;a",
        "a&gt;",
        "a&#9;b",
        "a&#x1F;b",
        "a\u007Fb"
      ]

      assert names(written) == written
    end

    test "is as written with a character reference that is no character's" do
      written = ["&#0;a", "&#x110000;a", "&#xD800;a", "a&bogus;"]

      assert names(written) == written
    end

    test "is as written for a leading colon written as a character reference" do
      assert names(["&#58;main_page"]) == ["&#58;main_page"]
    end

    defp names(written) do
      written
      |> Enum.map_join(&"{{#{&1}}}")
      |> WikitextEx.parse!()
      |> Enum.map(&AST.template_name/1)
    end
  end

  describe "params/1" do
    test "are a template's parameters by name, an unnamed one by its position" do
      [template] = WikitextEx.parse!("{{convert|3798|m|abbr=on}}")

      assert AST.params(template) == %{"1" => ["3798"], "2" => ["m"], "abbr" => ["on"]}
    end

    test "have a named value without the whitespace at its ends, and an unnamed one with it" do
      [template] = WikitextEx.parse!("{{convert| 3798 |2= m |abbr = on \n}}")

      assert AST.params(template) == %{"1" => [" 3798 "], "2" => ["m"], "abbr" => ["on"]}
    end

    test "keep a no-break space at the ends of a named parameter's name and value" do
      [template] = WikitextEx.parse!("{{convert|\u00A0abbr\u00A0= \u00A0on\u00A0\t}}")

      assert AST.params(template) == %{"\u00A0abbr\u00A0" => ["\u00A0on\u00A0"]}
    end

    test "have the last of two values for one parameter, however each is written" do
      [template] = WikitextEx.parse!("{{convert|2=ft|3798|m|abbr=on|abbr=off}}")

      assert AST.params(template) == %{"1" => ["3798"], "2" => ["m"], "abbr" => ["off"]}
    end

    test "have a value as nodes, a link or a template in it whole" do
      [template] =
        WikitextEx.parse!("{{Infobox mountain|range = [[Hohe Tauern]] in {{lang|de|Tirol}} }}")

      assert %{
               "range" => [
                 {:link, %{target: "Hohe Tauern"}, []},
                 " in ",
                 {:template, %{name: "lang"}, _params}
               ]
             } = AST.params(template)
    end

    test "see past a comment to the whitespace at a named value's ends" do
      [template] =
        WikitextEx.parse!("{{Infobox mountain|photo = <!-- file --> A.jpg <!-- no prefix -->\n}}")

      assert AST.params(template) == %{
               "photo" => [
                 {:comment, %{content: " file "}, []},
                 "A.jpg",
                 {:comment, %{content: " no prefix "}, []}
               ]
             }
    end

    test "leave a comment in a parameter's name out" do
      [template] = WikitextEx.parse!("{{convert|3798|m| abbr <!-- short form --> = on}}")

      assert AST.params(template) == %{"1" => ["3798"], "2" => ["m"], "abbr" => ["on"]}
    end

    test "have no nodes for a named value that is empty or whitespace" do
      [template] = WikitextEx.parse!("{{Infobox mountain|photo=|caption= \n}}")

      assert AST.params(template) == %{"photo" => [], "caption" => []}
    end
  end

  describe "param/2" do
    test "is one parameter's value, as params/1 has it" do
      [template] = WikitextEx.parse!("{{convert|3798|m|abbr = on |abbr= off }}")

      assert AST.param(template, "abbr") == ["off"]
    end

    test "is an unnamed parameter's value by its position" do
      [template] = WikitextEx.parse!("{{convert|3798| m }}")

      assert AST.param(template, "2") == [" m "]
    end

    test "is nil for a parameter the template does not have" do
      [template] = WikitextEx.parse!("{{convert|3798|m}}")

      assert AST.param(template, "3") == nil
    end

    test "is no nodes for a parameter the template has without a value" do
      [template] = WikitextEx.parse!("{{convert|3798|m|abbr=}}")

      assert AST.param(template, "abbr") == []
    end
  end

  describe "attributes/1" do
    test "are a tag's attributes by lowercase name, the last of a name winning" do
      [tag] = WikitextEx.parse!(~s(<span class="a" CLASS='b' hidden>x</span>))

      assert AST.attributes(tag) == %{"class" => "b", "hidden" => ""}
    end

    test "are a table cell's attributes too" do
      [{:table, _meta, [cell | _cells]}] = WikitextEx.parse!(~s({|\n| style="color:red" | x\n|}))

      assert AST.attributes(cell) == %{"style" => "color:red"}
    end
  end
end
