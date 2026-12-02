# gbpublisher

Aplicación de escritorio (Gambas 3, Linux Mint Cinnamon + X11) para la
producción editorial académica de libros y revistas. Single Source
Publishing: un XML canónico por pieza (DocBook 5.2 para capítulos,
JATS 1.4 para artículos) y todas las salidas derivadas por XSLT con
Saxon-HE. Usuarios: el equipo editorial, no los autores.

## Cómo trabajar en este proyecto

1. Antes de responder una consulta técnica, ir al corpus:
   ~/05_Proyectos/gbPublisher/docs/corpus.md. Primer filtro: los
   títulos de las entradas (### CÓDIGO — título) y sus relaciones;
   después, leer las entradas vigentes que correspondan y seguir las
   remisiones internas. Si este texto y el corpus se contradicen, gana
   el corpus.
2. La app genera archivos; no envía nada a ningún servicio. Depósitos
   e indexadores se cargan a mano. Lo único que sale a la red son las
   consultas de solo lectura de SC-105 (Crossref, OpenCitations,
   OpenAIRE), que se muestran y no se aplican solas.
3. Base: solo MySQL, nunca MariaDB. Instalación local por defecto;
   el modo cliente-servidor está en BBDD_LEEME.md.

## Estado (actualizado: 2026-12-02)

- Libros: terminado; en etapa de detección de fallos.
- Revistas: operativo, con el rediseño en curso
  (claude/rediseno-revistas.md).
- En relevamiento, fuera del cierre de libros: salida de metadatos
  hacia Thoth (claude/thoth-relevamiento.md).
- Roadmap: PubMed/PMC.

## Licencia

BSL 1.1, pasa a GPLv3 a los cinco años de cada release. Uso gratuito
para revistas y sellos que no cobran APC.
