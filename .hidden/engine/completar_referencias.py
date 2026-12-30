#!/usr/bin/env python3
# -*- coding: utf-8 -*-
# Busca en catálogos públicos los datos que le faltan a cada referencia — gbpublisher
# ============================================================================
# LO LANZA completar_referencias.sh (TAREA «Completar referencias» DE LA PESTAÑA
# «Asistente», SC-129). NO USA NINGÚN MODELO, NO TOCA LA BASE: LEE UN TSV QUE
# DEJA GAMBAS Y ESCRIBE OTRO. SOLO BIBLIOTECA ESTÁNDAR.
#
# USO
#   completar_referencias.py <entrada.tsv> <salida.tsv> <guardado.json>
#
# ENTRADA: UN RENGLÓN POR DATO DE LA BASE
#   id TAB clave TAB tipo TAB campo TAB valor
#
# SALIDA
#   S servicio motivo                          UN CATÁLOGO QUE NO RESPONDIÓ
#   R id estado                                hallada | dudosa | sin | falla | aparte
#   C id n segura fuente enlace titulo autores anio tipo donde fecha porque
#                                              LA FICHA n DEL CATÁLOGO
#   D id n clase campo actual hallado motivo   UN DATO DE ESA FICHA:
#                                              clase = completar | duda
#   UN hallado VACÍO PROPONE QUITAR EL DATO.
#
# QUÉ CATÁLOGOS, Y PARA QUÉ
#   Crossref      TODAS, MENOS LAS PÁGINAS WEB. SIN mailto (SC-105), UNA BÚSQUEDA
#                 POR SEGUNDO: ES SU LÍMITE PARA QUIEN NO SE IDENTIFICA
#   OpenAlex      ARTÍCULOS, CAPÍTULOS Y TESIS QUE CROSSREF NO TIENE. SIN CLAVE
#                 ADMITE UNAS CIEN BÚSQUEDAS POR DÍA
#   OPEN LIBRARY SE MIDIÓ CON 58 LIBROS Y CAPÍTULOS DE UN LIBRO REAL Y NO DIO
#   NINGÚN DATO NUEVO: NO SE USA
#
# LAS REGLAS (DECIDIDAS POR ALBERTO, 30/12/2026)
#   1. UN CAMPO VACÍO SE COMPLETA; UNO DISTINTO ES UNA DUDA
#   2. EL AÑO Y LAS PERSONAS SON SIEMPRE UNA DUDA: EL CATÁLOGO NO SABE QUÉ
#      EDICIÓN USÓ EL AUTOR DEL LIBRO
#   3. SIN ISBN NI ISSN: SE IMPRIMIRÍAN EN UNAS REFERENCIAS SÍ Y EN OTRAS NO
#   4. SI NO ES SEGURO QUE SEA LA MISMA OBRA, SE DICE: DECIDE LA PERSONA
#
# LO CONSULTADO SE GUARDA 30 DÍAS (guardado.json): «BUSCAR» OTRA VEZ SOLO
# PREGUNTA POR LO NUEVO, Y LO QUE FALLÓ SE VUELVE A PEDIR.
#
# CÓDIGOS: 0 BIEN · 3 ALGÚN CATÁLOGO NO RESPONDIÓ · 1 NO SE PUDO · 130 Ctrl+C
# ============================================================================

import difflib
import html
import json
import os
import re
import sys
import time
import unicodedata
import urllib.error
import urllib.parse
import urllib.request

AGENTE = "gbpublisher (https://github.com/albertomoyano/gbpublisher)"
# SE PUEDEN CAMBIAR PARA PROBAR CON UN SERVIDOR PROPIO
URL_CROSSREF = os.environ.get("GBP_CROSSREF", "https://api.crossref.org/works")
URL_OPENALEX = os.environ.get("GBP_OPENALEX", "https://api.openalex.org/works")
PAUSA = float(os.environ.get("GBP_PAUSA", "1.1"))
VIGENCIA = 30 * 86400
VERSION_GUARDADO = 2
# CON TRES FALLAS SEGUIDAS, EL CATÁLOGO SE DA POR CAÍDO EN ESTA CORRIDA
FALLAS_TOLERADAS = 3

ARTICULO = {"article"}
PARTE = {"incollection", "inbook", "inproceedings", "conference", "bookinbook", "suppbook"}
LIBRO = {"book", "collection", "mvbook", "mvcollection", "proceedings", "mvproceedings", "reference", "manual", "booklet"}
TESIS = {"thesis", "phdthesis", "mastersthesis"}
INFORME = {"report", "techreport"}

NOMBRE_TIPO = {
    "journal-article": "artículo", "book-chapter": "capítulo", "book-section": "capítulo",
    "book-part": "parte de un libro", "book": "libro", "monograph": "libro",
    "edited-book": "libro colectivo", "reference-book": "obra de referencia",
    "proceedings-article": "ponencia", "proceedings": "actas", "dissertation": "tesis",
    "report": "informe", "posted-content": "versión previa en un repositorio",
    "peer-review": "reseña", "dataset": "datos", "reference-entry": "entrada de una obra de referencia",
}


# ---------------------------------------------------------------- 1. LA TERMINAL

COLOR = sys.stdout.isatty()


def pinta(codigo, texto):
    return "\033[%sm%s\033[0m" % (codigo, texto) if COLOR else texto


def decir(marca, texto, codigo="38;2;148;163;184"):
    print("  %s %s" % (pinta(codigo, marca), texto), flush=True)


# ------------------------------------------------------------------- 2. TEXTOS

def limpio(v):
    """UN RENGLÓN, SIN MARCAS NI ENTIDADES. LOS CATÁLOGOS TRAEN <i> Y &amp;amp;"""
    if v is None:
        return ""
    v = html.unescape(html.unescape(str(v)))
    v = re.sub(r"</?[a-zA-Z][^<>]*>", "", v)
    return re.sub(r"\s+", " ", v).strip()


def sin_latex(v):
    """EL VALOR DE LA BASE, PARA COMPARAR: SIN ÓRDENES NI LLAVES"""
    v = v.replace("\\&", "&")
    v = re.sub(r"\\[a-zA-Z]+\s*", "", v)
    return v.replace("{", "").replace("}", "")


def norma(v):
    """MINÚSCULAS, SIN TILDES NI SIGNOS"""
    v = unicodedata.normalize("NFD", sin_latex(v or "").lower())
    v = "".join(c for c in v if not unicodedata.combining(c))
    return " ".join(re.findall(r"[^\W_]+", v))


def parecido(a, b):
    """DE 0 A 1. UN TÍTULO SIN SU SUBTÍTULO VALE 0.95"""
    a, b = norma(a), norma(b)
    if not a or not b:
        return 0.0
    if a == b:
        return 1.0
    corto, largo = sorted((a, b), key=len)
    if len(corto.split()) >= 3 and largo.startswith(corto + " "):
        return 0.95
    return difflib.SequenceMatcher(None, a, b, autojunk=False).ratio()


def romano(v):
    m = re.fullmatch(r"M{0,3}(CM|CD|D?C{0,3})(XC|XL|L?X{0,3})(IX|IV|V?I{0,3})", v.upper())
    if not v or not m:
        return v
    valores = {"I": 1, "V": 5, "X": 10, "L": 50, "C": 100, "D": 500, "M": 1000}
    total, previo = 0, 0
    for c in reversed(v.upper()):
        n = valores[c]
        total += -n if n < previo else n
        previo = max(previo, n)
    return str(total)


def numero(v):
    """«Vol. XXVII», «n.º 27» Y «27» SON LO MISMO"""
    v = re.sub(r"^(vol|volumen|volume|v|n|no|nro|num|numero|issue)\s+(o\s+)?(?=\S)", "", norma(v))
    return romano(v)


def paginas(v):
    """[DESDE, HASTA] SIN CEROS NI ABREVIADAS (131-9 ES 131-139)"""
    p = re.findall(r"[a-zA-Z]*\d+|[ivxlcdm]+", (v or "").lower())
    if len(p) >= 2 and p[0].isdigit() and p[1].isdigit() and len(p[1]) < len(p[0]):
        p[1] = p[0][:len(p[0]) - len(p[1])] + p[1]
    return p[:2]


def anio(v):
    m = re.search(r"\d{4}", v or "")
    return m.group(0) if m else ""


def para_la_base(v):
    """EL & VA COMO LO PIDE EL .bib (SC-57)"""
    return re.sub(r"(?<!\\)&", r"\\&", v)


# ----------------------------------------------------------------- 3. PERSONAS

def personas(v):
    """[(APELLIDO, NOMBRE)] DE UNA LISTA DE biblatex"""
    lista = []
    for p in re.split(r"\s+and\s+", v or ""):
        p = p.strip()
        if not p or p.lower() == "others":
            continue
        if p.startswith("{"):
            lista.append((sin_latex(p), ""))
            continue
        familia, coma, nombre = p.partition(",")
        lista.append((familia.strip(), nombre.strip()))
    return lista


def mismo_apellido(a, b):
    """«Anderete Schwal» Y «Anderete»: UNA PALABRA LARGA EN COMÚN ALCANZA"""
    a = {x for x in norma(a).split() if len(x) > 2} or set(norma(a).split())
    b = {x for x in norma(b).split() if len(x) > 2} or set(norma(b).split())
    return bool(a & b)


def con_iniciales(nombre):
    p = re.findall(r"[^\W\d_]+", nombre)
    return bool(p) and all(len(x) == 1 for x in p)


def lista_biblatex(ps):
    return " and ".join("%s, %s" % p if p[1] else p[0] for p in ps)


# ------------------------------------------------------------ 4. LOS CATÁLOGOS

class Caido(Exception):
    pass


class Servicio:
    """UN CATÁLOGO: SU RITMO, SUS REINTENTOS Y SI SIGUE EN PIE"""

    def __init__(self, nombre, pausa):
        self.nombre, self.pausa = nombre, pausa
        self.ultimo, self.fallas, self.motivo = 0.0, 0, ""

    def pedir(self, url):
        """EL JSON; None SI NO EXISTE (404). Caido SI NO SE PUDO"""
        if self.motivo:
            raise Caido(self.motivo)
        falla = ""
        for espera in (0, 4, 12):
            if espera:
                time.sleep(espera if PAUSA else 0)
            falta = self.ultimo + self.pausa - time.monotonic()
            if falta > 0:
                time.sleep(falta)
            self.ultimo = time.monotonic()
            pedido = urllib.request.Request(url, headers={"User-Agent": AGENTE, "Accept": "application/json"})
            try:
                with urllib.request.urlopen(pedido, timeout=30) as r:
                    datos = json.loads(r.read().decode("utf-8"))
                self.fallas = 0
                return datos
            except urllib.error.HTTPError as e:
                if e.code == 404:
                    self.fallas = 0
                    return None
                falla = "respondió con el error %d" % e.code
                if e.code == 429:
                    falla = "pidió esperar: se llegó a su límite de búsquedas"
                elif e.code < 500:
                    break
            except (OSError, ValueError) as e:
                # EL DETALLE TÉCNICO, A LA TERMINAL
                decir("⚠", "%s: %s" % (self.nombre, limpio(getattr(e, "reason", e))[:120]))
                falla = "no respondió (¿hay conexión a internet?)"
        self.fallas += 1
        if self.fallas >= FALLAS_TOLERADAS:
            self.motivo = falla
        raise Caido(falla)


crossref = Servicio("Crossref", PAUSA)
openalex = Servicio("OpenAlex", PAUSA / 4)


def cita(texto):
    return urllib.parse.quote(texto, safe="")


def ficha_crossref(m):
    """LO QUE SE USA DE UN REGISTRO DE CROSSREF"""
    def uno(c):
        v = m.get(c)
        return limpio(v[0]) if isinstance(v, list) and v else ""

    def gente(c):
        # HAY REVISTAS QUE CARGAN LA LISTA DOS VECES; Y LAS INSTITUCIONES NO
        # TRAEN APELLIDO Y NOMBRE
        lista, vistos = [], set()
        for a in m.get(c) or []:
            uno_ = (limpio(a.get("family")), limpio(a.get("given")))
            if all(uno_) and norma(" ".join(uno_)) not in vistos:
                vistos.add(norma(" ".join(uno_)))
                lista.append(list(uno_))
        return lista

    anios = {}
    for c in ("published-print", "published-online", "issued"):
        try:
            anios[c] = str(int(m[c]["date-parts"][0][0]))
        except (KeyError, IndexError, TypeError, ValueError):
            pass
    titulo, sub = uno("title"), uno("subtitle")
    if sub and norma(sub) not in norma(titulo):
        titulo = titulo.rstrip(".:") + ". " + sub
    return {
        "fuente": "Crossref", "doi": limpio(m.get("DOI")).lower(), "tipo": limpio(m.get("type")),
        "enlace": "https://doi.org/" + limpio(m.get("DOI")), "titulo": titulo,
        "autores": gente("author"), "editores": gente("editor"),
        "anio": anios.get("published-print") or anios.get("issued") or anios.get("published-online") or "",
        "anios": sorted(set(anios.values())), "en_papel": "published-print" in anios,
        "volumen": limpio(m.get("volume")), "numero": limpio(m.get("issue") or (m.get("journal-issue") or {}).get("issue")),
        "paginas": limpio(m.get("page")), "eid": limpio(m.get("article-number")),
        "donde": uno("container-title"), "editorial": limpio(m.get("publisher")),
        "lugar": limpio(m.get("publisher-location")),
    }


TIPO_OPENALEX = {"book-chapter": "book-chapter", "book": "book", "dissertation": "dissertation",
                 "report": "report", "preprint": "posted-content", "dataset": "dataset"}


def ficha_openalex(m):
    b = m.get("biblio") or {}
    lugar = m.get("primary_location") or {}
    origen = lugar.get("source") or {}
    revista = origen.get("type") == "journal"
    tipo = TIPO_OPENALEX.get(m.get("type"), "journal-article")
    if tipo == "journal-article" and not revista and not (b.get("volume") or b.get("issue")):
        tipo = "posted-content"
    desde, hasta = limpio(b.get("first_page")), limpio(b.get("last_page"))
    doi = re.sub(r"^https?://doi\.org/", "", limpio(m.get("doi"))).lower()
    autores = []
    for a in m.get("authorships") or []:
        n = limpio((a.get("author") or {}).get("display_name")).split()
        # OPENALEX NO SEPARA APELLIDO Y NOMBRE: SIRVE PARA RECONOCER, NO PARA CARGAR
        if n:
            autores.append([" ".join(n), ""])
    return {
        "fuente": "OpenAlex", "doi": doi, "tipo": tipo,
        "enlace": "https://doi.org/" + doi if doi else limpio(lugar.get("landing_page_url") or m.get("id")),
        "titulo": limpio(m.get("title")), "autores": autores, "editores": [],
        "anio": str(m.get("publication_year") or ""), "anios": [str(m.get("publication_year") or "")],
        "en_papel": False, "volumen": limpio(b.get("volume")), "numero": limpio(b.get("issue")),
        "paginas": desde + "-" + hasta if desde and hasta and desde != hasta else "", "eid": "",
        "donde": limpio(origen.get("display_name")) if revista else "", "editorial": "", "lugar": "",
    }


# ------------------------------------------------------- 5. ¿ES LA MISMA OBRA?

class Entrada:
    def __init__(self, id_, clave, tipo):
        self.id, self.clave, self.tipo, self.c = id_, clave, tipo.lower().lstrip("@"), {}

    def __getitem__(self, campo):
        return self.c.get(campo, "")

    @property
    def gente(self):
        return personas(self["author"] or self["editor"])

    @property
    def anio(self):
        return anio(self["date"]) or anio(self["year"])

    @property
    def titulo(self):
        return self["title"] + ((". " + self["subtitle"]) if self["subtitle"] else "")

    @property
    def donde(self):
        return self["journaltitle"] or self["booktitle"] or self["maintitle"]


def familia(tipo):
    for nombre, grupo in (("articulo", ARTICULO), ("parte", PARTE), ("libro", LIBRO), ("tesis", TESIS), ("informe", INFORME)):
        if tipo in grupo:
            return nombre
    return ""


ESPERADO = {
    "articulo": {"journal-article"},
    "parte": {"book-chapter", "book-section", "book-part", "reference-entry", "proceedings-article"},
    "libro": {"book", "monograph", "edited-book", "reference-book", "proceedings"},
    "tesis": {"dissertation"},
    "informe": {"report", "book", "monograph", "report-component"},
}


def juzgar(e, f):
    """(SEGURA, PORQUÉ) SI PUEDE SER LA MISMA OBRA; None SI NO LO ES"""
    fam = familia(e.tipo)
    p = parecido(e.titulo, f["titulo"])
    if p < 0.95:
        p = max(p, parecido(e["title"], f["titulo"]))
    autor = any(mismo_apellido(a[0], b[0]) for a in e.gente[:3] for b in f["autores"] + f["editores"])
    donde = parecido(e.donde, f["donde"]) if e.donde and f["donde"] else 0
    mismo_lugar = donde >= 0.6 or bool(norma(e.donde) and norma(f["donde"]) and
                                       (norma(e.donde) in norma(f["donde"]) or norma(f["donde"]) in norma(e.donde)))

    # --- LO QUE SE DESCARTA SIN PREGUNTAR ---
    if p < 0.6 or not autor:
        return None
    # EL MISMO AUTOR CON UN TÍTULO SOLO PARECIDO: VALE LA PENA PREGUNTAR SI ES
    # DEL MISMO TIPO Y DEL MISMO AÑO. SI NO, ES OTRO TRABAJO SUYO
    if p < 0.8 and (f["tipo"] not in ESPERADO[fam] or not e.anio or e.anio not in f["anios"]):
        return None
    # «INTRODUCCIÓN», «PRESENTACIÓN»: EL TÍTULO NO DICE NADA SIN EL LIBRO
    if len(norma(e["title"]).split()) < 3 and fam != "libro" and not mismo_lugar:
        return None
    # EL DOI DE UN ARTÍCULO CON EL TÍTULO DE UN LIBRO ES EL DE SU RESEÑA
    if fam == "libro" and f["tipo"] in ("journal-article", "peer-review", "book-chapter", "book-section"):
        return None

    # --- LO QUE QUEDA EN DUDA, CON SU MOTIVO ---
    dudas = []
    if f["tipo"] not in ESPERADO[fam]:
        dudas.append("en el catálogo es de otro tipo (%s)" % NOMBRE_TIPO.get(f["tipo"], f["tipo"] or "sin tipo"))
    if p < 0.9:
        dudas.append("el título no es igual")
    if e.anio and f["anio"] and e.anio not in f["anios"]:
        lejos = min(abs(int(e.anio) - int(a)) for a in f["anios"] if a)
        mismo_volumen = mismo_lugar and bool(f["volumen"] or f["numero"]) and (
            numero(e["volume"]) == numero(f["volumen"]) or numero(e["number"]) == numero(f["numero"]))
        if lejos > 1 and not mismo_volumen:
            dudas.append("el año no coincide")
    if fam == "articulo" and f["fuente"] == "Crossref" and e.donde and f["donde"] and not mismo_lugar:
        dudas.append("la revista es otra")
    # DE OTRO TIPO Y DE OTRO AÑO: ES OTRA VERSIÓN, NO SIRVE PARA ESTA CITA
    if len(dudas) > 1:
        return None
    return (not dudas, "".join(dudas))


# ----------------------------------------------------- 6. QUÉ DATOS SE PROPONEN

def comparar(e, f):
    """[(CLASE, CAMPO, ACTUAL, HALLADO, MOTIVO)]"""
    fam, datos = familia(e.tipo), []

    def dato(clase, campo, hallado, motivo=""):
        datos.append((clase, campo, e[campo], para_la_base(hallado) if campo != "doi" else hallado, motivo))

    def completar(campo, hallado, motivo=""):
        if hallado and not e[campo]:
            dato("completar", campo, hallado, motivo)

    # --- PERSONAS: SIEMPRE UNA DUDA ---
    if f["fuente"] == "Crossref" and e["author"] and f["autores"]:
        mias, suyas, armada = e.gente, f["autores"], []
        libres = list(mias)
        faltan, abiertas = [], []
        for familia_, nombre in suyas:
            igual = next((m for m in libres if mismo_apellido(m[0], familia_)), None)
            if igual is None:
                faltan.append(familia_)
                armada.append((familia_, nombre))
                continue
            libres.remove(igual)
            if con_iniciales(igual[1]) and not con_iniciales(nombre):
                abiertas.append(igual[0])
                armada.append((igual[0], nombre))
            else:
                armada.append(igual)
        # SI EN LA BASE HAY ALGUIEN QUE EL CATÁLOGO NO TIENE, LA LISTA DEL
        # CATÁLOGO ESTÁ INCOMPLETA: NO SE PROPONE. CON «others», NO SE DESPLIEGA
        if (faltan or abiertas) and not libres and not re.search(r"\band\s+others\b", e["author"]):
            motivo = []
            if faltan:
                motivo.append("falta " + ", ".join(faltan) if len(faltan) == 1 else "faltan " + ", ".join(faltan))
            if abiertas:
                motivo.append("nombre completo en lugar de la inicial: " + ", ".join(abiertas))
            dato("duda", "author", lista_biblatex(armada), "; ".join(motivo))
    if fam == "parte" and f["editores"] and not e["editor"]:
        dato("duda", "editor", lista_biblatex([tuple(x) for x in f["editores"]]), "quiénes figuran a cargo del libro")

    # --- EL TÍTULO, SI CAMBIAN LAS PALABRAS ---
    # UN TÍTULO TODO EN MAYÚSCULAS O MÁS CORTO QUE EL DE LA BASE NO ENSEÑA NADA
    a, b = norma(e.titulo), norma(f["titulo"])
    if f["fuente"] == "Crossref" and a and b and a != b and not f["titulo"].isupper() and not a.startswith(b) and not e["subtitle"]:
        if a.replace(" ", "") != b.replace(" ", ""):
            dato("duda", "title", f["titulo"], "le falta el subtítulo" if b.startswith(a + " ") else "cambian palabras del título")

    # --- EL AÑO, EN EL CAMPO QUE USA LA ENTRADA ---
    if f["anio"]:
        campo = "date" if e["date"] or not e["year"] else "year"
        if not e.anio:
            dato("duda", campo, f["anio"], "la entrada no tiene año")
        elif e.anio not in f["anios"]:
            motivo = "cambia la cita en todo el libro"
            if not f["en_papel"]:
                motivo = "puede ser el año en que se subió a la red; " + motivo
            # UNA FECHA COMPLETA NO SE REEMPLAZA POR UN AÑO SOLO
            if re.fullmatch(r"\d{4}", e[campo].strip()):
                dato("duda", campo, f["anio"], motivo)

    if fam == "articulo":
        completar("journaltitle", f["donde"])
        vol, num = f["volumen"], f["numero"]
        # HAY REVISTAS QUE CARGAN EL AÑO COMO VOLUMEN
        if vol and vol in f["anios"]:
            vol = ""
        movido = bool(vol) and not e["volume"] and e["number"] and numero(e["number"]) == numero(vol) and numero(num) != numero(vol)
        if vol and not e["volume"]:
            dato("completar", "volume", vol, "hoy está cargado como número" if movido else "")
        elif vol and numero(vol) != numero(e["volume"]):
            dato("duda", "volume", vol)
        if movido:
            dato("duda", "number", num, "%s es el volumen, no el número%s" % (e["number"], "" if num else "; el catálogo no da número"))
        elif num and not e["number"]:
            # UNA ENTRADA SOLO CON VOLUMEN PUEDE TENER EL NÚMERO AHÍ
            dato("completar", "number", num)
        elif num and numero(num) != numero(e["number"]):
            dato("duda", "number", num)

    if fam in ("articulo", "parte"):
        mias, suyas = paginas(e["pages"]), paginas(f["paginas"])
        codigo = f["eid"] or (f["paginas"] if re.fullmatch(r"[a-zA-Z]+\d+", f["paginas"]) else "")
        if codigo:
            # UN ARTÍCULO SIN PÁGINAS LLEVA SU CÓDIGO EN eid
            if fam == "articulo" and not e["pages"]:
                completar("eid", codigo, "la revista usa este código en lugar de páginas")
        elif len(suyas) == 2 and suyas[0] != suyas[1]:
            valor = "-".join(suyas)
            if not e["pages"] and not e["eid"]:
                dato("completar", "pages", valor)
            elif e["pages"] and mias != suyas:
                dato("duda", "pages", valor, "" if mias else "lo cargado no son páginas")

    if fam == "parte":
        completar("booktitle", f["donde"])
        completar("publisher", f["editorial"])
        completar("location", f["lugar"])

    if f["doi"]:
        if not e["doi"]:
            dato("completar", "doi", f["doi"])
        elif doi_de(e["doi"]) != f["doi"] and f["fuente"] == "Crossref":
            dato("duda", "doi", f["doi"], "el catálogo tiene esta obra con otro DOI")
    return datos


def doi_de(v):
    v = re.sub(r"^https?://(dx\.)?doi\.org/", "", v.strip().replace("\\_", "_"), flags=re.I)
    return re.sub(r"^doi:\s*", "", v, flags=re.I).lower()


# ------------------------------------------------------- 7. UNA ENTRADA ENTERA

def huella(e):
    return "|".join((e.tipo, norma(e.titulo), norma(e.gente[0][0]) if e.gente else ""))


def consultar(e, g):
    """LLENA g (LO GUARDADO DE ESTA ENTRADA) CON LO QUE FALTE. True SI TODO RESPONDIÓ"""
    fam, bien = familia(e.tipo), True
    apellido = e.gente[0][0] if e.gente else ""

    # --- EL DOI QUE YA TIENE: EL CAMINO MÁS SEGURO ---
    doi = doi_de(e["doi"])
    if doi and g.get("doi") != doi and not any(f["doi"] == doi for f in g.get("crossref", [])):
        try:
            r = crossref.pedir(URL_CROSSREF + "/" + cita(doi))
            g["doi"] = doi
            g["por_doi"] = ficha_crossref(r.get("message", {})) if r else None
        except Caido:
            bien = False
    if doi and g.get("por_doi") and g.get("doi") == doi and juzgar(e, g["por_doi"]):
        return bien

    # --- CROSSREF, POR AUTOR, TÍTULO Y AÑO ---
    if "crossref" not in g:
        try:
            texto = " ".join((sin_latex(apellido), sin_latex(e.titulo), e.anio)).strip()
            r = crossref.pedir(URL_CROSSREF + "?rows=5&query.bibliographic=" + cita(texto[:400]))
            g["crossref"] = [ficha_crossref(m) for m in ((r or {}).get("message") or {}).get("items") or []]
        except Caido:
            bien = False
    if any((juzgar(e, f) or (False,))[0] for f in g.get("crossref", [])):
        return bien

    # --- OPENALEX, LO QUE CROSSREF NO TIENE. DE LOS LIBROS NO DA NADA ÚTIL ---
    if fam != "libro" and "openalex" not in g:
        try:
            # DOS PUNTOS, COMAS Y SIGNOS SON ÓRDENES DE SU BUSCADOR
            r = openalex.pedir(URL_OPENALEX + "?per-page=5&search=" + cita(norma(e.titulo)[:300]) +
                               "&select=id,doi,title,authorships,publication_year,type,biblio,primary_location")
            g["openalex"] = [ficha_openalex(m) for m in (r or {}).get("results") or []]
        except Caido:
            bien = False
    return bien


def resolver(e, g):
    """(ESTADO, [(FICHA, SEGURA, PORQUÉ, DATOS)])"""
    fichas = []

    # --- 1. LA DE SU DOI ---
    doi = doi_de(e["doi"])
    por_doi = g.get("por_doi") if doi and g.get("doi") == doi else None
    if not por_doi and doi:
        por_doi = next((f for f in g.get("crossref", []) if f["doi"] == doi), None)
    if por_doi:
        j = juzgar(e, por_doi)
        if j:
            # SU PROPIO DOI Y EL MISMO TÍTULO: ES ESTA OBRA AUNQUE CAMBIE EL AÑO
            fichas.append((por_doi, True, "", comparar(e, por_doi)))
        elif parecido(e["title"], por_doi["titulo"]) < 0.6 and por_doi["titulo"]:
            fichas.append((por_doi, True, "", [("duda", "doi", e["doi"], "",
                          "este DOI es de otra obra: «%s»" % por_doi["titulo"][:150])]))

    # --- 2. LAS QUE SE ENCONTRARON BUSCANDO: UNA SEGURA, O HASTA DOS EN DUDA ---
    if not any(f[3] == [] or all(d[1] != "doi" for d in f[3]) for f in fichas):
        candidatas = []
        for f in g.get("crossref", []) + g.get("openalex", []):
            j = juzgar(e, f)
            if j and not any(c[0]["doi"] and c[0]["doi"] == f["doi"] for c in candidatas):
                candidatas.append((f, j[0], j[1], comparar(e, f)))
        seguras = [c for c in candidatas if c[1]]
        # ENTRE DOS SEGURAS, LA DEL MISMO AÑO
        seguras.sort(key=lambda c: e.anio not in c[0]["anios"])
        fichas += seguras[:1] if seguras else [c for c in candidatas if c[3]][:2]

    if not fichas:
        return "sin", []
    return ("hallada" if any(f[1] for f in fichas) else "dudosa"), fichas


# -------------------------------------------------------------- 8. PRINCIPAL

def leer_entradas(ruta):
    entradas = {}
    with open(ruta, encoding="utf-8") as f:
        for linea in f:
            c = linea.rstrip("\n").split("\t")
            if len(c) != 5:
                continue
            e = entradas.setdefault(c[0], Entrada(*c[:3]))
            if c[3] and c[4].strip():
                e.c[c[3]] = c[4].strip()
    return list(entradas.values())


def guardar(ruta, texto):
    with open(ruta + ".tmp", "w", encoding="utf-8") as f:
        f.write(texto)
    os.replace(ruta + ".tmp", ruta)


def donde_dice(f):
    partes = [f["donde"]]
    if f["volumen"]:
        partes.append("vol. " + f["volumen"])
    if f["numero"]:
        partes.append("n.º " + f["numero"])
    if f["paginas"]:
        partes.append("págs. " + f["paginas"])
    return ", ".join(p for p in partes if p)


def main():
    if len(sys.argv) != 4:
        print("Uso: completar_referencias.py <entrada.tsv> <salida.tsv> <guardado.json>", file=sys.stderr)
        return 1
    entradas = leer_entradas(sys.argv[1])
    ruta_guardado = sys.argv[3]
    try:
        with open(ruta_guardado, encoding="utf-8") as f:
            guardado = json.load(f)
        if guardado.get("version") != VERSION_GUARDADO:
            raise ValueError
    except (OSError, ValueError, AttributeError):
        guardado = {"version": VERSION_GUARDADO, "entradas": {}}
    ya = guardado["entradas"]
    ahora, renglones, total = time.time(), [], len(entradas)
    ultimo_guardado = time.monotonic()
    interrumpido = False

    for i, e in enumerate(entradas, 1):
        # --- LO QUE NO SE BUSCA: PÁGINAS WEB, PELÍCULAS, SIN TÍTULO ---
        if not familia(e.tipo) or not norma(e["title"]) or not e.gente:
            renglones.append(("R", e.id, "aparte"))
            continue
        g = ya.get(e.id)
        if not g or g.get("huella") != huella(e) or ahora - g.get("t", 0) > VIGENCIA:
            g = {"huella": huella(e), "t": int(ahora)}
        try:
            bien = consultar(e, g)
        except KeyboardInterrupt:
            interrumpido = True
        # TAMBIÉN AL CORTAR: LO QUE ESTA ENTRADA YA TENÍA NO SE PIERDE
        ya[e.id] = g
        if interrumpido:
            break
        estado, fichas = resolver(e, g)
        if estado == "sin" and not bien:
            estado = "falla"
        renglones.append(("R", e.id, estado))
        cuantos = sum(len(f[3]) for f in fichas)
        for n, (f, segura, porque, datos) in enumerate(fichas, 1):
            autores = "; ".join((a[0] + ", " + a[1]) if a[1] else a[0] for a in f["autores"][:6])
            if len(f["autores"]) > 6:
                autores += "; y otros"
            renglones.append(("C", e.id, n, int(segura), f["fuente"], f["enlace"], f["titulo"], autores, f["anio"],
                              NOMBRE_TIPO.get(f["tipo"], f["tipo"]), donde_dice(f), time.strftime("%d/%m/%Y", time.localtime(g["t"])), porque))
            for clase, campo, actual, hallado, motivo in datos:
                renglones.append(("D", e.id, n, clase, campo, actual, hallado, motivo))
        rotulo = "%d/%d  %s" % (i, total, e.clave)
        if estado == "hallada":
            decir("✓", rotulo + ("  %d dato(s)" % cuantos if cuantos else "  completa"), "38;2;134;239;172")
        elif estado == "dudosa":
            decir("?", rotulo + "  hay una parecida", "38;2;250;204;21")
        elif estado == "falla":
            decir("⚠", rotulo + "  sin respuesta", "38;2;250;204;21")
        else:
            decir("·", rotulo + "  no está")
        # LO YA PEDIDO NO SE PIERDE SI ALGO CORTA LA CORRIDA
        if time.monotonic() - ultimo_guardado > 10:
            guardar(ruta_guardado, json.dumps(guardado, ensure_ascii=False))
            ultimo_guardado = time.monotonic()

    # LO DE ENTRADAS QUE YA NO ESTÁN EN EL PROYECTO NO SE CONSERVA
    ids = {e.id for e in entradas}
    guardado["entradas"] = {k: v for k, v in ya.items() if k in ids}
    guardar(ruta_guardado, json.dumps(guardado, ensure_ascii=False))
    avisos = [s for s in (crossref, openalex) if s.motivo or s.fallas]
    for s in avisos:
        renglones.insert(0, ("S", s.nombre, s.motivo or "no respondió a una búsqueda"))
    if interrumpido:
        return 130
    guardar(sys.argv[2], "".join("\t".join(re.sub(r"[\t\r\n]+", " ", str(c)) for c in r) + "\n" for r in renglones))
    return 3 if avisos else 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        sys.exit(130)
