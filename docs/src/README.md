# Fuentes de los documentos

| Documento | Fuente |
|---|---|
| `docs/Hoja_de_datos_RadLink-130.pdf` | `docs/datasheet.md`, el mismo que se lee en GitHub |
| `docs/Informe_RadLink-130.pdf` | `informe.tex` |
| `docs/Anexo_historia_de_las_versiones.pdf` | `anexo.tex` |

`bash docs/src/armar.sh` arma los tres, y con `hoja`, `informe` o `anexo`, uno solo. Necesita pandoc, XeLaTeX y las fuentes TeX Gyre y Latin Modern. Sin instalar nada, el informe y el anexo también se arman en Overleaf: se sube esta carpeta y se elige XeLaTeX.

`figuras.py` dibuja las figuras de la hoja de datos, y con `layout`, la del informe. Las demás imágenes de `fig/` salieron de ediciones anteriores.
