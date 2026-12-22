**Español** | [English](README.en.md)

> [!IMPORTANT]
> Si usted considera instalar gbpublisher en su equipo, primero debe leer **[LEER-INSTALADOR.md](LEER-INSTALADOR.md)**.

> [!WARNING]
> **Linux Mint 27 todavía no fue probado con gbpublisher.** No actualice el sistema: el paso a Mint 27 puede romper la instalación. Linux Mint 22.3 tiene soporte hasta abril de 2029, así que no hay apuro: la migración se hará más adelante, cuando esté probada, y se anunciará aquí.

**gbpublisher** es un sistema de producción editorial para libros académicos y revistas científicas. Lleva el trabajo desde el manuscrito hasta las salidas finales —PDF, EPUB, HTML y los XML que piden los indexadores— a partir de una única fuente XML canónica: DocBook 5 para libros y JATS 1.4 para revistas.

Es una aplicación de escritorio para GNU/Linux con arquitectura cliente-servidor. El equipo editorial trabaja sobre una base MySQL compartida, aunque cada persona esté en su casa. La usan quienes producen el libro o la revista (edición, corrección, maquetación y coordinación), no está pensada para autores.

Los textos se escriben en Markdown y se normalizan con Pandoc. Las salidas salen del XML canónico por XSLT y se componen con LuaLaTeX. El PDF es la referencia, el EPUB y el HTML reproducen fielmente su estructura. Las herramientas críticas del proceso (Pandoc, Saxon-HE, xindy y los validadores) se instalan en versiones fijas, así que un título puede regenerarse idéntico años después.

Cada editorial instala su propia copia, es dueña de sus datos y maneja sus propias credenciales: no hay servidor central ni intermediarios. Solo se usan estándares abiertos.

---

## Instalación

**gbpublisher se instala con su instalador, `instalador.sh`.** Es lo único que hay que descargar: el instalador descarga e instala todo lo demás, incluida la propia aplicación.

Antes de ejecutarlo, lea **[LEER-INSTALADOR.md](LEER-INSTALADOR.md)**: explica qué necesita, cómo se ejecuta, qué hace en su computadora y qué hacer si algo falla. El instalador pregunta si lo leyó antes de empezar.

Cada versión publica su propio instalador en la página de [versiones](https://github.com/albertomoyano/gbpublisher/releases), con la línea para copiar en una terminal.

**Aviso de versión nueva.** Al arrancar, una vez por día, la aplicación consulta en GitHub cuál es la última versión publicada y avisa si es más nueva que la instalada. La consulta no envía datos del usuario ni de sus proyectos, pero GitHub ve la dirección IP del equipo. Se desactiva desmarcando «Revisar si existe una nueva versión» en la ventana de inicio; la elección se recuerda.

---

## Modelo de producción

gbpublisher implementa un flujo **Single Source Publishing**: el contenido se redacta en Markdown, se transforma a un XML canónico y se enriquece con metadatos desde una base de datos MySQL. El resultado es un **XML canónico validado** (JATS para revistas y DocBook para libros) que actúa como fuente única para todas las salidas editoriales.

![Single Source Publishing](diagrama.png)

Desde ese XML canónico se generan:

- **Revistas:** PDF, EPUB 3 y HTML; los XML para Crossref, DOAJ, SciELO y Redalyc/Marcalyc.
- **Libros:** PDF compuesto con LuaLaTeX (también PDF/A), EPUB 3 y HTML.

PubMed Central figura en el plan de trabajo; todavía no está implementado.

Este enfoque garantiza reproducibilidad, trazabilidad y portabilidad total de los contenidos, sin depender de plataformas propietarias ni servicios externos.

---

## Estado del desarrollo

- **Revistas:** operativo, desde el ingreso del manuscrito hasta las salidas para indexadores, web e impresión.
- **Libros:** en desarrollo activo. Ya produce títulos completos con índices, glosario, siglas, notas y bibliografía en APA, ISO 690, IEEE y Vancouver.

---

## Funcionalidades principales

**Gestión de metadatos**
- Autores, afiliaciones, ORCID, ROR
- Referencias bibliográficas (BibTeX/BibLaTeX)
- Palabras clave, datos institucionales, información para indexadores
- Control del flujo editorial: estado de cada pieza y publicación

**Edición y producción**
- Editor integrado con resaltado de sintaxis para Markdown y XML
- Generación y validación del XML canónico con Saxon-HE
- Transformación a múltiples salidas mediante XSLT 2.0

**Validación y calidad**
- El canónico se valida con su esquema (RNG o DTD) y con reglas Schematron propias y de JATS4R
- Cada salida pasa por su validador: epubcheck, veraPDF, el Nu Html Checker (vnu) y packtools para SciELO
- Verificación de DOI contra Crossref; consulta de ORCID
- Los archivos para DOAJ y Crossref se generan y validan en la aplicación, y se suben a mano a cada servicio

**Auditor de XML externos**
- Revisa un JATS producido fuera de gbpublisher: estructura, DTD y un subconjunto de reglas de JATS4R

---

## Requisitos del sistema

- **Linux Mint 22 con escritorio Cinnamon** (única plataforma soportada; se recomienda la 22.3). Linux Mint 27 todavía no fue probado.
- **Servidor de pantalla X11**
- Gambas 3.22 con Qt 6 (la instala el paquete `.deb`)
- MySQL 8
- Java
- TeX Live completo
- xmllint

Las herramientas que deciden el resultado de una salida no se toman del sistema: se instalan en versiones fijas en `/opt` desde la propia aplicación (menú **Acerca de → Controlar integridad del sistema**, con un proyecto abierto). Son Pandoc 3.1.3, Saxon-HE 12.9, epubcheck 4.2.6, veraPDF 1.30.1, packtools 4.18.2, el validador de HTML vnu 26.7.3, el validador de DocBook jing 20220510 y xindy 2.5.1, que compone los índices del PDF de libros. Sin vnu, el HTML no se genera; sin xindy, no se genera el PDF de libros; sin jing, los canónicos de libros se generan pero no se validan contra el esquema DocBook.

---

## Licencia

gbpublisher se distribuye bajo la **Business Source License 1.1 (BSL 1.1)**.

**Uso permitido sin costo:** producción editorial de revistas científicas o académicas que no cobren APC (Article Processing Charges) a los autores, bajo cualquier denominación.

**Uso que requiere licencia comercial:** revistas que cobren APC, servicios editoriales para terceros, plataformas SaaS y redistribución del software.

Cada versión publicada convierte automáticamente su licencia a **GPL-3.0-or-later** transcurridos cinco años desde su fecha de lanzamiento.

Véase [LICENSE.md](LICENSE.md) para los términos completos.

---

## Información del proyecto

- Repositorio: [https://github.com/albertomoyano/gbpublisher](https://github.com/albertomoyano/gbpublisher)
- Instalación: [LEER-INSTALADOR.md](LEER-INSTALADOR.md)
- Base de datos: [BBDD_LEEME.md](BBDD_LEEME.md). El trabajo con un servidor remoto por VPN, para un equipo o para una persona con más de una computadora, está validado desde la versión X.Y.Z-VPN.
- Arquitectura: [ARCHITECTURE.md](ARCHITECTURE.md)
- Consultas sobre licenciamiento: [contacto@estudio2a.ar](mailto:contacto@estudio2a.ar)
- Cómo apoyar el proyecto: [SUPPORT_MODEL.md](SUPPORT_MODEL.md)

**Copyright © 2026 Alberto Moyano**
