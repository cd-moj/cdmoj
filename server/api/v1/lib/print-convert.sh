#!/bin/bash
# lib/print-convert.sh — o arquivo que o time mandou imprimir → PDF. Roda DENTRO do confine (lib/confine.sh; quem chama é o `_pr_convert` e o
# `_pr_text2pdf` do print.sh): só enxerga a pasta de trabalho e o arquivo. Uma largada para o arquivo inteiro (file, iconv, paps, gs, magick,
# qpdf, soffice, pdfinfo). Nada de lib da API aqui: ela não alcançaria nada e não precisa.
#   print-convert.sh text <src> <out.pdf> <nome> <rodapé> <work> <fonte do rodapé>      rc 0 = saiu
#   print-convert.sh any  <src> <out.pdf> <nome> <rodapé> <work> <fonte do rodapé>      stdout = nº de páginas; rc 0 = saiu
# O stderr é o <id>.err da tarefa: só o caminho do texto escreve nele.
MODE="$1" SRC="$2" OUT="$3" NAME="$4" FOOT="$5" WORK="$6" FONT="$7"

# --- TEXTO -> PDF: o caminho que a sala mais usa (código-fonte) ------------------------------
# Três coisas, e cada uma existe por causa de um incidente:
#
# 1. **iconv p/ UTF-8.** O paps só lê UTF-8 e ABORTA em byte inválido ("Error while converting
#    input from 'UTF-8' to UTF-8"). Um `.cpp` salvo no Dev-C++/Windows vem em CP1252, e um
#    `// solução` no comentário basta para o time não receber o papel. `-c` descarta o que não
#    converter: perder um acento é melhor que perder a impressão inteira.
# 2. **`nl -ba` numera TODAS as linhas** (inclusive as em branco): quem lê código no papel
#    aponta para o número.
# 3. **paps -> PostScript -> ps2pdf.** ⚠ NADA de `--format=pdf`: a imagem tem **paps 0.6.8**,
#    que não conhece a opção e morre com "Command line error: Unknown option --format=pdf" —
#    e o `2>/dev/null` engolia a mensagem. No DEV o paps é 0.8 e aceita, e foi assim que isto
#    passou pela revisão e chegou à sala em dia de prova (mesma família do jq 1.7 × 1.8: o dev
#    aceita, a imagem recusa). PostScript é o denominador comum de todas as versões.
#
# IDENTIFICAÇÃO EM TODA PÁGINA, em dois lugares porque um só não coube:
#   topo    (paps `--header`)  <data>   <nome-do-arquivo>   Page N
#   rodapé  (selo do qpdf)     <login do time> - <arquivo> - tarefa #N
# Com trinta folhas empilhadas na mesa, e uma delas se soltando da folha de rosto, é isso que
# diz de quem é o papel.
text2pdf() {  # <src> <out.pdf>
  local src="$1" out="$2" name="$NAME" foot="$FOOT" work="$WORK" enc
  # o `--header` do paps imprime O NOME DO ARQUIVO que ele recebeu (não há opção de título
  # nesta versão), então o nome do arquivo numerado é o que aparece no alto de cada página.
  # ⚠ CURTO: a data que o paps escreve à esquerda come metade da linha, a fonte do cabeçalho é
  # FIXA (não acompanha o `--font`) e um título de mais de ~14 caracteres SOBREPÕE a data —
  # medido. Por isso o login do time não cabe aqui: ele vai no rodapé, logo abaixo.
  name="$(basename -- "${name:-arquivo}" | tr -cd 'A-Za-z0-9._+-')"; [[ -n "$name" ]] || name=arquivo   # + p/ sol.c++
  mkdir -p "$work/txt" || return 1   # pasta própria: um texto chamado doc.pdf não pode cair em cima da saída
  enc="$(file -b --mime-encoding "$src" 2>/dev/null)"
  { case "$enc" in
      utf-8|us-ascii|'') cat "$src" ;;
      *) iconv -c -f "$enc" -t UTF-8 "$src" || cat "$src" ;;
    esac
  } | nl -ba -w3 -s' | ' > "$work/txt/$name"
  [[ -s "$work/txt/$name" ]] || return 1
  # O paps 0.8 (dev) escreve PostScript pela cairo, que só sabe usar o /tmp de todos — fechado aqui — e sai com rc 0 e VAZIO. O PDF dele não
  # precisa do /tmp; o da imagem (0.6.8) não conhece o `--format` e faz o PostScript sozinho. Vazio nunca vira folha em branco.
  local -a pp=( paps --header --paper=a4 --font='Monospace 11' )
  ( cd "$work/txt" && "${pp[@]}" -- "$name" ) > "$work/txt.ps"
  if [[ -s "$work/txt.ps" ]]; then ps2pdf "$work/txt.ps" "$out"
  else ( cd "$work/txt" && "${pp[@]}" --format=pdf -- "$name" ) > "$out"; fi
  [[ -s "$out" ]] || return 1

  # O RODAPÉ é um SELO: uma página A4 TRANSPARENTE (`xc:none`) que o `qpdf --overlay --repeat=1`
  # carimba em TODAS as páginas — o `--repeat` é o ponto, senão só a primeira folha sairia
  # identificada. O selo entra no PDF uma única vez (as páginas referenciam o mesmo XObject),
  # então o custo não cresce com o tamanho da listagem.
  # ⚠ o texto do `-annotate` é INTERPRETADO pelo ImageMagick: `%` é escape de propriedade e
  # `@arquivo` manda LER o arquivo. O nome do arquivo vem do time — saneie antes de anotar.
  # Se magick ou qpdf falharem, fica o PDF sem rodapé: o papel sai correto, só menos
  # identificado — nunca deixar de imprimir por causa do carimbo.
  foot="$(printf '%s' "$foot" | tr -cd 'A-Za-z0-9._ #-' | tr -s ' ' | cut -c1-120)"
  [[ -n "$foot" ]] || return 0
  local -a st=( magick -size 1240x1754 xc:none -gravity south -pointsize 26 -fill '#333' )
  [[ -n "$FONT" ]] && st+=( -font "$FONT" )
  st+=( -annotate +0+40 "$foot" -units PixelsPerInch -density 150 "$work/stamp.pdf" )
  "${st[@]}" && [[ -s "$work/stamp.pdf" ]] \
    && qpdf "$out" --overlay "$work/stamp.pdf" --repeat=1 -- "$work/stamped.pdf" \
    && [[ -s "$work/stamped.pdf" ]] && mv -f "$work/stamped.pdf" "$out"
  [[ -s "$out" ]]
}

pages(){ pdfinfo "$1" 2>/dev/null | awk '/^Pages:/{print $2; exit}'; }
any2pdf() {
  local mime enc ext inp
  mime="$(file -b --mime-type "$SRC" 2>/dev/null)"
  case "$mime" in
    application/pdf)
      cp "$SRC" "$OUT"
      pdfinfo "$OUT" >/dev/null 2>&1 && return 0
      qpdf --decrypt "$SRC" "$OUT" 2>/dev/null && pdfinfo "$OUT" >/dev/null 2>&1 && return 0
      gs -q -dNOPAUSE -dBATCH -sDEVICE=pdfwrite -sOutputFile="$OUT" "$SRC" >/dev/null 2>&1 && pdfinfo "$OUT" >/dev/null 2>&1 ;;
    image/*)
      magick "$SRC" -resize 1240x1754\> -background white -gravity center -extent 1240x1754 \
        -units PixelsPerInch -density 150 "$OUT" >/dev/null 2>&1 ;;
    text/*)
      # o caso mais comum da sala: .c .cpp .py .java .kt .txt
      text2pdf "$SRC" "$OUT" ;;
    *)
      enc="$(file -b --mime-encoding "$SRC" 2>/dev/null)"
      if [[ "$enc" != binary ]]; then text2pdf "$SRC" "$OUT"
      else
        # office/desconhecido: dá uma extensão real ao input p/ o soffice reconhecer e prever o nome de saída
        ext="${NAME##*.}"; ext="$(printf '%s' "$ext" | tr -cd 'A-Za-z0-9')"; [[ -n "$ext" && "$ext" != "$NAME" ]] || ext=bin
        inp="$WORK/input.$ext"; cp "$SRC" "$inp"
        soffice --headless -env:UserInstallation="file://$WORK/lo" --convert-to pdf --outdir "$WORK" "$inp" >/dev/null 2>&1
        [[ -f "$WORK/input.pdf" ]] && mv -f "$WORK/input.pdf" "$OUT"
      fi ;;
  esac
}

case "$MODE" in
  text) text2pdf "$SRC" "$OUT" >/dev/null ;;
  any)  any2pdf >/dev/null; [[ -s "$OUT" ]] || exit 1; n="$(pages "$OUT")"; [[ "$n" =~ ^[0-9]+$ ]] || exit 1; printf '%s\n' "$n" ;;
  *)    exit 2 ;;
esac
