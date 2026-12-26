# Draws a Markdown file in the terminal with Ladybird, see main.mjs. Ladybird
# itself comes from Homebrew on the Macs and from the ladybird input on NixOS.
{ pkgs, ... }:
let
  mermaid = pkgs.fetchurl {
    url = "https://registry.npmjs.org/mermaid/-/mermaid-13.0.0.tgz";
    hash = "sha512-0Uk8PJOpT+swi1Pl+tuja0rpeBFNpC8KXNQwFqyBvggxR3ywmM6fA4JJDSJCTjFvPHSjlly7dsuedjHZR4GGIQ==";
  };
in
pkgs.runCommandCC "markdown-preview" { nativeBuildInputs = [ pkgs.makeWrapper ]; } ''
  mkdir -p $out/share/markdown-preview
  cp ${./main.mjs} $out/share/markdown-preview/main.mjs
  cp ${./page.js} $out/share/markdown-preview/page.js
  cp ${./page.css} $out/share/markdown-preview/page.css
  cp ${./highlight.lua} $out/share/markdown-preview/highlight.lua
  $CC -O2 -Wall -Wextra -Werror -o $out/share/markdown-preview/relay ${./relay.c}
  tar -xzf ${mermaid} -C $out/share/markdown-preview --strip-components=2 package/dist/mermaid.min.js
  makeWrapper ${pkgs.lib.getExe pkgs.nodejs} $out/bin/markdown-preview \
    --add-flags $out/share/markdown-preview/main.mjs \
    --set CMARK_GFM ${pkgs.lib.getExe' pkgs.cmark-gfm "cmark-gfm"}
''
