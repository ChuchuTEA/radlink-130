#!/bin/bash
# Arma los PDF de docs/. Necesita pandoc, xelatex y las fuentes TeX Gyre y Latin Modern (texlive-xetex, texlive-fonts-recommended, tex-gyre).
#   bash docs/src/armar.sh [hoja|informe|anexo]        sin nada, los tres
set -e; cd "$(dirname "$0")"
export SOURCE_DATE_EPOCH=1798156800 FORCE_SOURCE_DATE=1          # si el texto no cambia, el PDF sale igual byte por byte
tex() { for i in 1 2 3; do xelatex -interaction=nonstopmode -halt-on-error "$1.tex" > "$1.salida" || { tail -30 "$1.salida"; exit 1; }; done; grep -E '^(Overfull|LaTeX Warning: Ref)' "$1.salida" || true; }
hoja() {
    (cd .. && pandoc datasheet.md -f markdown-tex_math_dollars-tex_math_single_backslash-raw_tex-raw_html-citations-smart-subscript-superscript -t latex --columns=60 --template=src/hoja_de_datos.latex --lua-filter=src/hoja_de_datos.lua -o src/hoja.tex)
    sed -i 's#{src/fig/#{fig/#g' hoja.tex; tex hoja; mv hoja.pdf ../Hoja_de_datos_RadLink-130.pdf; rm -f hoja.*
}
informe() { tex informe; mv informe.pdf ../Informe_RadLink-130.pdf; rm -f informe.{aux,log,out,salida}; }
anexo() { tex anexo; mv anexo.pdf ../Anexo_historia_de_las_versiones.pdf; rm -f anexo.{aux,log,out,salida}; }
for x in ${1:-hoja informe anexo}; do $x; done
