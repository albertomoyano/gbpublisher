#!/usr/bin/env python3
# ==============================================================================
# SCRIPT    : enviar_thoth.py
# PROPÓSITO : ENVÍA A THOTH, POR SU API GRAPHQL, EL JSON DEL LIBRO QUE ESCRIBIÓ
#             generar_thoth_libro.sh Y QUE SE VALIDÓ (SC-124): LO VALIDADO ES
#             LO ENVIADO. THOTH NO TIENE IMPORTADOR (TOBIAS STEINER,
#             13/12/2026): LA OBRA SE RECORRE POR NIVELES Y CADA ALTA DEVUELVE
#             EL ID QUE USA LA SIGUIENTE; LOS CAPÍTULOS SE ATAN AL LIBRO CON
#             HAS_CHILD.
# DECISIONES (ALBERTO, 15/12/2026):
#             - SIEMPRE FORTHCOMING: EL PASO A ACTIVE SE HACE EN LA WEB DE
#               THOTH. UNA OBRA FORTHCOMING SE PUEDE BORRAR; UNA PUBLICADA NO;
#             - LA COLECCIÓN SE BUSCA POR ISSN (O POR NOMBRE) Y SE CREA SI
#               FALTA;
#             - FASE 1: ALTA Y BORRADO. EL REENVÍO CON CAMBIOS (UPDATE CAMPO
#               POR CAMPO, SIN BORRAR Y RECREAR) ES LA FASE 2: UN LIBRO YA
#               ENVIADO SE BORRA Y SE VUELVE A ENVIAR.
#             - ARCHIVOS AL CDN DE THOTH SOLO SI LA CUENTA TIENE cdnWrite
#               (PLANES PAGOS; EN THOTH OASIS LA TAPA Y LOS ARCHIVOS QUEDAN
#               POR URL DE LA EDITORIAL, TOBY 15/12/2026). LA TAPA SUBE CON
#               enviar; EL PDF DE PANTALLA Y EL EPUB, CON subir, QUE ES UN
#               BOTÓN APARTE: SUBIDOS, EL TEXTO COMPLETO QUEDA PÚBLICO EN EL
#               CDN AUNQUE LA OBRA SIGA FORTHCOMING (ALBERTO, 15/12/2026).
# MODOS     : sellos     LA INSTANCIA Y LOS SELLOS QUE EL TOKEN ALCANZA (me)
#             comprobar  EL ESQUEMA VIVO CONTRA LO QUE ESTE SCRIPT MANDA:
#                        MUTACIONES, CAMPOS, OBLIGATORIOS Y CADA VALOR DE
#                        ENUM DEL JSON (INTROSPECCIÓN). NO ESCRIBE NADA
#             enviar     PRIMERO COMPRUEBA SIN ESCRIBIR (SELLO, REGISTRO,
#                        DOI); DESPUÉS CREA
#             borrar     BORRA LAS OBRAS DEL LIBRO QUE ANOTÓ EL REGISTRO,
#                        LOS CAPÍTULOS PRIMERO (BORRAR EL LIBRO NO BORRA SUS
#                        CAPÍTULOS, TOBY 13/12), SOLO SI SIGUEN FORTHCOMING.
#                        deleteWork BORRA TAMBIÉN SUS ARCHIVOS DEL CDN
#             subir      SUBE AL CDN DE THOTH LA TAPA, EL PDF DE PANTALLA Y EL
#                        EPUB DEL LIBRO YA ENVIADO (EXIGE cdnWrite Y DOI)
# USO       : python3 -I enviar_thoth.py MODO JSON REGISTRO DIARIO ID_LIBRO [SELLO]
#             python3 -I enviar_thoth.py subir JSON REGISTRO DIARIO ID_LIBRO PDF EPUB
#             JSON      salidas/thoth/thoth-l-<base>.json
#             REGISTRO  TSV QUE ESCRIBE GAMBAS DESDE thoth_registro (2.13.0):
#                       instancia TAB tipo TAB clave TAB thoth_id
#             DIARIO    TSV QUE ESTE SCRIPT ESCRIBE, UN RENGLÓN POR CADA ALTA
#                       O BAJA EN CUANTO THOTH LA CONFIRMA, Y QUE GAMBAS PASA
#                       A thoth_registro AUNQUE EL ENVÍO SE CORTE:
#                       instancia TAB tipo TAB clave TAB thoth_id TAB alta|baja
#             ID_LIBRO  libros_md.id_libro
#             SELLO     EL imprintId (SOLO enviar)
#             PDF EPUB  RUTAS DE LOS ARCHIVOS (SOLO subir); «-» SI NO HAY
#             LA TAPA ES EL ARCHIVO QUE NOMBRA gbpTapa EN EL JSON, RELATIVO A
#             LA CARPETA DEL PROYECTO, QUE ES LA QUE CONTIENE salidas/thoth/
#             EL SCRIPT NO TOCA LA BASE (SC-13): LEE Y ESCRIBE ARCHIVOS.
# CONFIG    : ~/.gbpublisher/thoth.conf, MODO 600 (VER probar_thoth.py). EL
#             TOKEN LO LEE ESTE SCRIPT Y NADIE MÁS: NO PASA POR GAMBAS, NI POR
#             LA LÍNEA DE COMANDOS, NI POR LA SALIDA.
# SALIDA    : EL CONTRATO DE LA SOLAPA DE VALIDACIONES (m_Validaciones): UN
#             REGISTRO POR LÍNEA, SIETE CAMPOS SEPARADOS POR NUL:
#               objeto grupo comprobacion estado encontrado esperado detalle
# RETORNA   : 0 TERMINÓ SIN ERRORES; 1 TERMINÓ CON ERRORES (EN LOS
#             REGISTROS); 2 NO PUDO EMPEZAR (MENSAJE EN stderr)
# ==============================================================================
import hashlib
import json
import os
import stat
import sys
import urllib.error
import urllib.request

RUTA_CONF = os.path.expanduser("~/.gbpublisher/thoth.conf")
MARCADO = "PLAIN_TEXT"
NO_ENCONTRADO = "No record was found"

# ------------------------------------------------------------------------------
# LO QUE SE MANDA: POR TIPO DE ENTRADA, LOS CAMPOS QUE SE COPIAN DEL JSON (CON
# EL MISMO NOMBRE: EL JSON YA TIENE LA FORMA DE THOTH) Y LOS IDS QUE PONE ESTE
# SCRIPT. comprobar LO CONTRASTA CON EL ESQUEMA VIVO: UNA SOLA LISTA
# ------------------------------------------------------------------------------
CAMPOS = {
    "NewWork": ["workType", "workStatus", "edition", "doi", "publicationDate",
                "place", "pageCount", "pageBreakdown", "imageCount", "tableCount",
                "audioCount", "videoCount", "license", "copyrightHolder",
                "landingPage", "lccn", "oclc", "generalNote", "bibliographyNote",
                "toc", "resourcesDescription", "coverUrl", "coverCaption",
                "firstPage", "lastPage", "pageInterval"],
    "NewTitle": ["localeCode", "fullTitle", "title", "subtitle", "canonical"],
    "NewAbstract": ["content", "localeCode", "abstractType", "canonical"],
    "NewBiography": ["content", "canonical", "localeCode"],
    "NewLanguage": ["languageCode", "languageRelation"],
    "NewSubject": ["subjectType", "subjectCode", "subjectOrdinal"],
    "NewContributor": ["firstName", "lastName", "fullName", "orcid", "website"],
    "NewContribution": ["contributionType", "mainContribution", "firstName",
                        "lastName", "fullName", "contributionOrdinal"],
    "NewAffiliation": ["affiliationOrdinal", "position"],
    "NewInstitution": ["institutionName", "institutionDoi", "ror", "countryCode"],
    "NewFunding": ["program", "projectName", "projectShortname", "grantNumber"],
    "NewPublication": ["publicationType", "isbn"],
    "NewLocation": ["landingPage", "fullTextUrl", "locationPlatform", "canonical"],
    "NewSeries": ["seriesType", "seriesName", "issnPrint", "issnDigital", "seriesUrl"],
    "NewIssue": ["issueOrdinal", "issueNumber"],
    "NewWorkRelation": ["relationType", "relationOrdinal"],
    # LAS REFERENCIAS: EL TEXTO EN EL ESTILO DEL LIBRO Y EL DOI SI LO HAY
    # (THOTH EXIGE UNO DE LOS DOS: reference_doi_andor_unstructured_citation)
    "NewReference": ["referenceOrdinal", "doi", "unstructuredCitation"],
}
IDS = {
    "NewWork": ["imprintId"], "NewTitle": ["workId"], "NewAbstract": ["workId"],
    "NewBiography": ["contributionId"], "NewLanguage": ["workId"],
    "NewSubject": ["workId"], "NewContributor": [],
    "NewContribution": ["workId", "contributorId"],
    "NewAffiliation": ["contributionId", "institutionId"], "NewInstitution": [],
    "NewFunding": ["workId", "institutionId"], "NewPublication": ["workId"],
    "NewLocation": ["publicationId"], "NewSeries": ["imprintId"],
    "NewIssue": ["seriesId", "workId"],
    "NewWorkRelation": ["relatorWorkId", "relatedWorkId"],
    "NewReference": ["workId"],
}
# LA MUTACIÓN DE CADA TIPO, EL ID QUE DEVUELVE Y SI LLEVA markupFormat
MUTACION = {
    "NewWork": ("createWork", "workId", False),
    "NewTitle": ("createTitle", "titleId", True),
    "NewAbstract": ("createAbstract", "abstractId", True),
    "NewBiography": ("createBiography", "biographyId", True),
    "NewLanguage": ("createLanguage", "languageId", False),
    "NewSubject": ("createSubject", "subjectId", False),
    "NewContributor": ("createContributor", "contributorId", False),
    "NewContribution": ("createContribution", "contributionId", False),
    "NewAffiliation": ("createAffiliation", "affiliationId", False),
    "NewInstitution": ("createInstitution", "institutionId", False),
    "NewFunding": ("createFunding", "fundingId", False),
    "NewPublication": ("createPublication", "publicationId", False),
    "NewLocation": ("createLocation", "locationId", False),
    "NewSeries": ("createSeries", "seriesId", True),
    "NewIssue": ("createIssue", "issueId", False),
    "NewWorkRelation": ("createWorkRelation", "workRelationId", False),
    "NewReference": ("createReference", "referenceId", False),
}
CONSULTAS = ["me", "work", "workByDoi", "contributor", "contributorsByOrcids",
             "institution", "institutions", "series", "serieses"]
BAJAS = ["deleteWork"]
SUBIDAS = ["initFrontcoverFileUpload", "initPublicationFileUpload", "completeFileUpload"]
# LOS LÍMITES DE THOTH v1.19.0 (thoth-api/src/model/file/policy.rs), EN BYTES:
# SE CONTROLAN ANTES DE PEDIR LA SESIÓN DE SUBIDA
KIB, MIB, GIB = 1024, 1024 ** 2, 1024 ** 3
LIMITES = {"tapa": (50 * KIB, 50 * MIB), "publicacion": (50 * KIB, 5 * GIB)}
# LO QUE THOTH ACEPTA POR FORMATO: TIPO MIME Y EXTENSIÓN DECLARADOS
FORMATOS = {"PDF": ("application/pdf", "pdf"), "EPUB": ("application/epub+zip", "epub")}


class ErrorThoth(Exception):
    """UN ERROR QUE DEVOLVIÓ THOTH O LA RED, CON SU MENSAJE."""


# EL MENSAJE DE THOTH v1.19.0 CUANDO EL SELLO NO TIENE ALMACENAMIENTO
# (thoth-api/src/storage/mod.rs, StorageConfig::from_imprint): FALTAN EL
# BUCKET, EL DOMINIO DEL CDN O LA DISTRIBUCIÓN, QUE SOLO CARGA UN
# SUPERUSUARIO DE THOTH. LLEGA ANTES DE ESCRIBIR NADA EN THOTH
SIN_ALOJAMIENTO = "not configured for file hosting"
AVISO_ALOJAMIENTO = ("el sello no tiene almacenamiento de archivos en Thoth "
                     "(cdnWrite no alcanza; lo configura Thoth)")


# ==============================================================================
# 1. SALIDA: REGISTROS Y DIARIO
# ==============================================================================
class Informe:
    # ============================================
    # Función   : __init__
    # Propósito : Prepara la salida de registros y el diario
    # Parámetros: objeto As str — el nombre del JSON (columna de la grilla);
    #             diario As str — ruta del diario
    # Retorna   : Informe
    # ============================================
    def __init__(self, objeto, diario):
        self.objeto = objeto
        self.ruta_diario = diario
        self.errores = 0
        self.instancia = ""

    # ============================================
    # Función   : reg
    # Propósito : Escribe un registro del contrato (siete campos por NUL)
    # Parámetros: grupo, comprobacion, estado, encontrado, esperado, detalle
    #             As str
    # Retorna   : None
    # ============================================
    def reg(self, grupo, comprobacion, estado, encontrado="", esperado="", detalle=""):
        # UN SALTO DE LÍNEA O UN NUL ROMPERÍAN EL CONTRATO: VAN COMO ESPACIO
        campos = [self.objeto, grupo, comprobacion, estado, encontrado, esperado, detalle]
        campos = [str(c).replace("\x00", " ").replace("\n", " ").replace("\r", " ") for c in campos]
        sys.stdout.write("\x00".join(campos) + "\n")
        sys.stdout.flush()
        if estado == "ERROR":
            self.errores += 1

    # ============================================
    # Función   : anotar
    # Propósito : Agrega un renglón al diario y lo baja a disco en el acto:
    #             si el envío se corta, lo creado ya quedó anotado
    # Parámetros: tipo, clave, thoth_id, accion (alta|baja) As str
    # Retorna   : None
    # ============================================
    def anotar(self, tipo, clave, thoth_id, accion):
        clave = clave.replace("\t", " ").replace("\n", " ")
        with open(self.ruta_diario, "a", encoding="utf-8") as h:
            h.write("\t".join([self.instancia, tipo, clave, thoth_id, accion]) + "\n")
            h.flush()
            os.fsync(h.fileno())


# ==============================================================================
# 2. CONEXIÓN
# ==============================================================================
# ============================================
# Función   : leer_conf
# Propósito : Lee thoth.conf; se niega si otros lo pueden leer
# Parámetros: (ninguno)
# Retorna   : tuple — (instancia, url, token)
# ============================================
def leer_conf():
    # --- 1. EL ARCHIVO, SOLO DE SU DUEÑO ---
    if not os.path.isfile(RUTA_CONF):
        raise SystemExit("No existe " + RUTA_CONF + ": cree el archivo con la instancia, la URL y el token (modo 600).")
    modo = stat.S_IMODE(os.stat(RUTA_CONF).st_mode)
    if modo & 0o077:
        raise SystemExit(RUTA_CONF + " tiene modo " + oct(modo) + ": tiene que ser 600 (chmod 600).")

    # --- 2. CLAVE=VALOR ---
    datos = {}
    with open(RUTA_CONF, encoding="utf-8") as h:
        for renglon in h:
            renglon = renglon.strip()
            if renglon == "" or renglon.startswith("#") or "=" not in renglon:
                continue
            clave, valor = renglon.split("=", 1)
            datos[clave.strip()] = valor.strip()

    # --- 3. LA INSTANCIA ELEGIDA ---
    instancia = datos.get("instancia", "")
    if instancia not in ("prueba", "produccion"):
        raise SystemExit("En thoth.conf, instancia= tiene que ser prueba o produccion.")
    url = datos.get("url_" + instancia, "")
    token = datos.get("token_" + instancia, "")
    if not url.startswith("https://") or token == "":
        raise SystemExit("En thoth.conf faltan url_" + instancia + " (https://…) o token_" + instancia + ".")
    return instancia, url, token


class Thoth:
    # ============================================
    # Función   : __init__
    # Propósito : Guarda el endpoint y el token
    # Parámetros: url As str; token As str
    # Retorna   : Thoth
    # ============================================
    def __init__(self, url, token):
        self.url = url
        self._token = token

    # ============================================
    # Función   : pedir
    # Propósito : Manda una operación GraphQL y devuelve data; un error de
    #             GraphQL o de HTTP sale como ErrorThoth, sin el token
    # Parámetros: consulta As str; variables As dict
    # Retorna   : dict — data
    # ============================================
    def pedir(self, consulta, variables=None):
        # --- 1. EL PEDIDO ---
        cuerpo = json.dumps({"query": consulta, "variables": variables or {}}).encode("utf-8")
        pedido = urllib.request.Request(self.url, data=cuerpo, method="POST", headers={
            "Content-Type": "application/json",
            "Authorization": "Bearer " + self._token,
            "User-Agent": "gbpublisher-enviar-thoth",
        })

        # --- 2. LA RESPUESTA ---
        # SIN REINTENTOS: REPETIR UNA MUTACIÓN PUEDE CREAR DOS VECES LO MISMO
        try:
            with urllib.request.urlopen(pedido, timeout=60) as r:
                respuesta = json.loads(r.read().decode("utf-8"))
        except urllib.error.HTTPError as e:
            raise ErrorThoth("HTTP " + str(e.code) + ": " + e.read().decode("utf-8", "replace")[:300])
        except (urllib.error.URLError, TimeoutError, OSError) as e:
            raise ErrorThoth("sin conexión: " + str(e))

        # --- 3. LOS ERRORES DE GRAPHQL LLEGAN CON 200 ---
        if respuesta.get("errors"):
            raise ErrorThoth("; ".join(str(x.get("message", x)) for x in respuesta["errors"]))
        return respuesta.get("data") or {}

    # ============================================
    # Función   : buscar
    # Propósito : Como pedir, pero «no encontrado» devuelve None en lugar
    #             de error: Thoth contesta así a un ID o un DOI que no tiene
    # Parámetros: consulta As str; variables As dict; campo As str
    # Retorna   : dict o None
    # ============================================
    def buscar(self, consulta, variables, campo):
        try:
            return self.pedir(consulta, variables).get(campo)
        except ErrorThoth as e:
            if NO_ENCONTRADO in str(e):
                return None
            raise

    # ============================================
    # Función   : crear
    # Propósito : Arma el data de un tipo con sus campos y sus IDs, y lo crea
    # Parámetros: tipo As str — NewX; origen As dict — el objeto del JSON;
    #             ids As dict — los IDs que pone este script; extra As dict —
    #             valores que reemplazan a los del JSON
    # Retorna   : str — el ID que devolvió Thoth
    # ============================================
    def crear(self, tipo, origen, ids, extra=None):
        # --- 1. EL DATA: LO QUE EL JSON TRAE, SIN NULOS ---
        data = {}
        for campo in CAMPOS[tipo]:
            valor = (extra or {}).get(campo, origen.get(campo))
            # NI NULO NI VACÍO: THOTH RECHAZA UN TEXTO VACÍO (CHECK
            # octet_length >= 1 EN SUS TABLAS) Y UN NULO ES NO MANDARLO
            if valor is not None and valor != "":
                data[campo] = valor
        for campo in IDS[tipo]:
            data[campo] = ids[campo]

        # --- 2. LA MUTACIÓN ---
        nombre, campo_id, con_marcado = MUTACION[tipo]
        if con_marcado:
            texto = "mutation($d: " + tipo + "!, $m: MarkupFormat) { " + nombre + "(markupFormat: $m, data: $d) { " + campo_id + " } }"
            variables = {"d": data, "m": MARCADO}
        else:
            texto = "mutation($d: " + tipo + "!) { " + nombre + "(data: $d) { " + campo_id + " } }"
            variables = {"d": data}
        return self.pedir(texto, variables)[nombre][campo_id]


# ==============================================================================
# 3. REGISTRO
# ==============================================================================
# ============================================
# Función   : leer_registro
# Propósito : Lee el volcado de thoth_registro de la instancia en uso
# Parámetros: ruta As str; instancia As str
# Retorna   : dict — (tipo, clave) → thoth_id
# ============================================
def leer_registro(ruta, instancia):
    registro = {}
    if not os.path.isfile(ruta):
        return registro
    with open(ruta, encoding="utf-8") as h:
        for renglon in h:
            partes = renglon.rstrip("\n").split("\t")
            # LOS IDS DE LA OTRA INSTANCIA NO VALEN ACÁ
            if len(partes) == 4 and partes[0] == instancia:
                registro[(partes[1], partes[2])] = partes[3]
    return registro


# ==============================================================================
# 4. MODO sellos
# ==============================================================================
# ============================================
# Función   : sellos
# Propósito : Informa los sellos que el token alcanza, con su editorial
# Parámetros: thoth As Thoth; inf As Informe
# Retorna   : None
# ============================================
def sellos(thoth, inf):
    datos = thoth.pedir("query { me { publisherContexts { publisher { publisherId publisherName "
                        "imprints { imprintId imprintName } } } } }")
    hay = False
    for pc in datos["me"]["publisherContexts"]:
        p = pc["publisher"]
        for i in p["imprints"]:
            inf.reg("Sellos", i["imprintName"], "INFO", i["imprintId"], p["publisherName"], p["publisherId"])
            hay = True
    if not hay:
        inf.reg("Sellos", "Sello", "ERROR", "ninguno", "", "el token no alcanza ningún sello: Thoth los tiene que crear")


# ==============================================================================
# 5. MODO comprobar
# ==============================================================================
# ============================================
# Función   : nombre_tipo
# Propósito : El tipo con nombre detrás de NON_NULL y LIST
# Parámetros: t As dict — tipo de la introspección
# Retorna   : tuple — (kind, name, no_nulo)
# ============================================
def nombre_tipo(t):
    no_nulo = t["kind"] == "NON_NULL"
    while t.get("ofType") is not None and t["kind"] in ("NON_NULL", "LIST"):
        t = t["ofType"]
    return t["kind"], t["name"], no_nulo


# ============================================
# Función   : valores_del_json
# Propósito : Junta, por nombre de campo, los valores escalares del JSON
# Parámetros: obra As dict; valores As dict — se llena
# Retorna   : None
# ============================================
def valores_del_json(nodo, valores):
    if isinstance(nodo, dict):
        for k, v in nodo.items():
            if isinstance(v, (dict, list)):
                valores_del_json(v, valores)
            elif isinstance(v, str):
                valores.setdefault(k, set()).add(v)
    elif isinstance(nodo, list):
        for v in nodo:
            valores_del_json(v, valores)


# ============================================
# Función   : comprobar
# Propósito : Contrasta el esquema vivo con lo que este script manda: que
#             existan las operaciones, que cada campo que se manda exista,
#             que no haya un obligatorio que no se manda y que cada valor de
#             enum del JSON lo acepte la instancia
# Parámetros: thoth As Thoth; obra As dict; inf As Informe
# Retorna   : None
# ============================================
def comprobar(thoth, obra, inf):
    # --- 1. LAS OPERACIONES ---
    raiz = thoth.pedir("query { __schema { queryType { fields { name } } mutationType { fields { name } } } }")["__schema"]
    consultas = {f["name"] for f in raiz["queryType"]["fields"]}
    mutaciones = {f["name"] for f in raiz["mutationType"]["fields"]}
    for nombre in CONSULTAS:
        inf.reg("Operaciones", "consulta " + nombre, "OK" if nombre in consultas else "ERROR",
                "está" if nombre in consultas else "no está")
    for nombre in [m[0] for m in MUTACION.values()] + BAJAS + SUBIDAS:
        inf.reg("Operaciones", "mutación " + nombre, "OK" if nombre in mutaciones else "ERROR",
                "está" if nombre in mutaciones else "no está")

    # --- 2. LOS CAMPOS DE CADA TIPO DE ENTRADA ---
    enums = {}
    consulta = ("query($n: String!) { __type(name: $n) { inputFields { name type { kind name "
                "ofType { kind name ofType { kind name ofType { kind name } } } } } } }")
    for tipo in CAMPOS:
        t = thoth.pedir(consulta, {"n": tipo}).get("__type")
        if t is None:
            inf.reg("Campos", tipo, "ERROR", "no existe")
            continue
        vivos = {}
        for c in t["inputFields"]:
            vivos[c["name"]] = nombre_tipo(c["type"])
        mandados = CAMPOS[tipo] + IDS[tipo]
        faltan = [c for c in mandados if c not in vivos]
        obligatorios = [c for c, (k, n, nn) in vivos.items() if nn and c not in mandados]
        if faltan or obligatorios:
            inf.reg("Campos", tipo, "ERROR", ", ".join(faltan) or "-", ", ".join(obligatorios) or "-",
                    "primero: campos que se mandan y Thoth no tiene; segundo: obligatorios que no se mandan")
        else:
            inf.reg("Campos", tipo, "OK", str(len(mandados)) + " campos")
        for c, (k, n, nn) in vivos.items():
            if k == "ENUM" and c in mandados:
                enums.setdefault(n, set()).add(c)

    # --- 3. LOS VALORES DE ENUM DEL JSON ---
    valores = {}
    valores_del_json(obra, valores)
    enums.setdefault("MarkupFormat", set())
    consulta = "query($n: String!) { __type(name: $n) { enumValues { name } } }"
    for enum, campos in sorted(enums.items()):
        t = thoth.pedir(consulta, {"n": enum}).get("__type")
        aceptados = {v["name"] for v in (t or {}).get("enumValues") or []}
        usados = set()
        for campo in campos:
            usados |= valores.get(campo, set())
        if enum == "MarkupFormat":
            usados = {MARCADO}
        rechazados = sorted(usados - aceptados)
        inf.reg("Valores", enum, "ERROR" if rechazados else "OK",
                ", ".join(rechazados) if rechazados else str(len(usados)) + " valor(es)",
                "", "valores del JSON que la instancia no acepta" if rechazados else "")


# ==============================================================================
# 6. MODO enviar
# ==============================================================================
class Envio:
    # ============================================
    # Función   : __init__
    # Propósito : Prepara un envío
    # Parámetros: thoth As Thoth; obra As dict; registro As dict;
    #             inf As Informe; id_libro As str; sello As str
    # Retorna   : Envio
    # ============================================
    def __init__(self, thoth, obra, registro, inf, id_libro, sello):
        self.t = thoth
        self.obra = obra
        self.reg = registro
        self.inf = inf
        self.clave_libro = "libro:" + id_libro
        self.sello = sello
        self.editorial = ""
        self.cdn = False
        self.raiz = ""
        # LO RESUELTO EN ESTE ENVÍO: UNA PERSONA EN VARIOS CAPÍTULOS SE
        # BUSCA UNA VEZ
        self.personas = {}
        self.instituciones = {}

    # ============================================
    # Función   : previo
    # Propósito : Todo lo que se puede controlar sin escribir: el sello, el
    #             registro, los DOI y las claves de las piezas. Un error acá
    #             no deja nada a medias
    # Parámetros: (ninguno)
    # Retorna   : bool — True si se puede enviar
    # ============================================
    def previo(self):
        inf = self.inf

        # --- 1. EL SELLO ESTÁ AL ALCANCE DEL TOKEN ---
        # cdnWrite ES POR EDITORIAL: DICE SI LA TAPA SE SUBE O QUEDA POR URL
        datos = self.t.pedir("query { me { publisherContexts { publisher { publisherId "
                             "imprints { imprintId imprintName } } permissions { cdnWrite } } } }")
        for pc in datos["me"]["publisherContexts"]:
            for i in pc["publisher"]["imprints"]:
                if i["imprintId"] == self.sello:
                    self.editorial = pc["publisher"]["publisherId"]
                    self.cdn = bool((pc.get("permissions") or {}).get("cdnWrite"))
                    inf.reg("Previo", "Sello", "OK", i["imprintName"], self.sello,
                            "con cdnWrite: la tapa se sube a Thoth" if self.cdn else "sin cdnWrite: la tapa queda por URL")
        if self.editorial == "":
            inf.reg("Previo", "Sello", "ERROR", self.sello, "", "el token no alcanza ese sello")
            return False

        # --- 2. EL LIBRO EN EL REGISTRO ---
        # FASE 1: UN LIBRO ENVIADO NO SE REENVÍA. SI LA OBRA YA NO ESTÁ EN
        # THOTH (SE BORRÓ EN LA WEB), EL REGISTRO SE LIMPIA Y SE SIGUE
        anterior = self.reg.get(("obra", self.clave_libro))
        if anterior:
            w = self.t.buscar("query($i: Uuid!) { work(workId: $i) { workId workStatus } }", {"i": anterior}, "work")
            if w:
                inf.reg("Previo", "Registro", "ERROR", anterior + " (" + w["workStatus"] + ")", "",
                        "el libro ya está en Thoth: «Borrar lo enviado» y volver a enviar (el reenvío con cambios es la fase 2)")
                return False
            for (tipo, clave), tid in list(self.reg.items()):
                if tipo in ("obra", "envio") and (clave == self.clave_libro or clave.startswith(self.clave_libro + "/")):
                    inf.anotar(tipo, clave, tid, "baja")
            inf.reg("Previo", "Registro", "AVISO", anterior, "", "estaba anotado pero ya no está en Thoth: se limpió el registro")
        else:
            inf.reg("Previo", "Registro", "OK", "sin envío anterior")

        # --- 3. LOS DOI: SI THOTH YA TIENE UNO, NO ES DE ESTE ENVÍO ---
        bien = True
        piezas = [("Libro", self.obra)] + [(etiqueta(r), r["relatedWork"]) for r in self.obra.get("relations", [])]
        for grupo, w in piezas:
            if not w.get("doi"):
                continue
            hallada = self.t.buscar("query($d: Doi!) { workByDoi(doi: $d) { workId workStatus } }", {"d": w["doi"]}, "workByDoi")
            if hallada:
                inf.reg("Previo", "DOI " + grupo, "ERROR", w["doi"], "",
                        "Thoth ya tiene ese DOI (" + hallada["workId"] + ") y no figura en el registro de este libro")
                bien = False
        if bien:
            inf.reg("Previo", "DOI", "OK", "ninguno está en Thoth")

        # --- 4. CADA PIEZA TRAE SU CLAVE LOCAL ---
        for r in self.obra.get("relations", []):
            if not r.get("gbpPieza"):
                inf.reg("Previo", "Clave de " + etiqueta(r), "ERROR", "ninguna", "cap-<id>",
                        "el JSON es anterior a esta versión: vuelva a generar la salida Thoth")
                bien = False
        return bien

    # ============================================
    # Función   : enviar
    # Propósito : Crea el libro, sus registros, sus colecciones y cada pieza
    #             atada con HAS_CHILD; anota cada obra en el diario
    # Parámetros: (ninguno)
    # Retorna   : None (un error de Thoth corta con ErrorThoth)
    # ============================================
    def enviar(self):
        inf = self.inf

        # --- 1. EL LIBRO ---
        libro = self.crear_obra(self.obra, "Libro")
        inf.anotar("obra", self.clave_libro, libro, "alta")
        self.registros(self.obra, libro, "Libro")

        # --- 2. LAS COLECCIONES (SOLO EL LIBRO) ---
        for n, issue in enumerate(self.obra.get("issues", []), 1):
            serie = self.coleccion(issue["series"])
            tid = self.t.crear("NewIssue", issue, {"seriesId": serie, "workId": libro})
            inf.reg("Libro", "Colección " + str(n), "OK", tid, issue["series"].get("seriesName", ""), "número " + str(issue.get("issueOrdinal")))

        # --- 3. LAS PIEZAS, EN ORDEN ---
        for r in self.obra.get("relations", []):
            grupo = etiqueta(r)
            pieza = self.crear_obra(r["relatedWork"], grupo)
            inf.anotar("obra", self.clave_libro + "/" + r["gbpPieza"], pieza, "alta")
            self.registros(r["relatedWork"], pieza, grupo)
            tid = self.t.crear("NewWorkRelation", r, {"relatorWorkId": libro, "relatedWorkId": pieza})
            inf.reg(grupo, "Relación", "OK", tid, r["relationType"] + " " + str(r["relationOrdinal"]))

        # --- 4. COMPLETO ---
        inf.anotar("envio", self.clave_libro, libro, "alta")
        inf.reg("Envío", "Resultado", "OK", libro, "FORTHCOMING",
                "completo; el paso a ACTIVE se hace en la web de Thoth")

        # --- 5. LA TAPA, AL FINAL ---
        # EL LIBRO YA ESTÁ COMPLETO: SI LA TAPA FALLA, SE REINTENTA CON
        # «Subir archivos», SIN BORRAR NI REENVIAR
        if self.cdn:
            tapa(self.t, self.obra, libro, self.raiz, inf, "con «Subir archivos» se vuelve a intentar")
        else:
            inf.reg("Libro", "Tapa", "INFO", self.obra.get("coverUrl") or "sin URL", "",
                    "la cuenta no tiene cdnWrite (Thoth Oasis): la tapa queda por la URL de la editorial")

    # ============================================
    # Función   : crear_obra
    # Propósito : Crea una obra en el sello, siempre FORTHCOMING y sin fecha
    #             de retiro (Thoth no la acepta en una obra no retirada)
    # Parámetros: w As dict — la obra del JSON; grupo As str
    # Retorna   : str — workId
    # ============================================
    def crear_obra(self, w, grupo):
        tid = self.t.crear("NewWork", w, {"imprintId": self.sello}, {"workStatus": "FORTHCOMING"})
        detalle = "" if w.get("workStatus") == "FORTHCOMING" else "en el JSON es " + str(w.get("workStatus")) + ": va FORTHCOMING"
        self.inf.reg(grupo, "Obra", "OK", tid, w.get("workType", ""), detalle)
        return tid

    # ============================================
    # Función   : registros
    # Propósito : Los registros de una obra: títulos, resúmenes, idiomas,
    #             materias, contribuciones, financiamiento, publicaciones y referencias
    # Parámetros: w As dict — la obra del JSON; wid As str — su workId;
    #             grupo As str
    # Retorna   : None
    # ============================================
    def registros(self, w, wid, grupo):
        inf = self.inf
        ids = {"workId": wid}

        # --- 1. TÍTULOS, RESÚMENES, IDIOMAS Y MATERIAS ---
        for x in w.get("titles", []):
            inf.reg(grupo, "Título " + x["localeCode"], "OK", self.t.crear("NewTitle", x, ids), "", "canónico" if x.get("canonical") else "")
        for x in w.get("abstracts", []):
            inf.reg(grupo, "Resumen " + x["abstractType"] + " " + x["localeCode"], "OK", self.t.crear("NewAbstract", x, ids))
        for x in w.get("languages", []):
            inf.reg(grupo, "Idioma " + x["languageCode"], "OK", self.t.crear("NewLanguage", x, ids), x["languageRelation"])
        for x in w.get("subjects", []):
            inf.reg(grupo, "Materia " + x["subjectType"] + " " + str(x["subjectOrdinal"]), "OK", self.t.crear("NewSubject", x, ids), x["subjectCode"])

        # --- 2. CONTRIBUCIONES, CON BIOGRAFÍAS Y AFILIACIONES ---
        for x in w.get("contributions", []):
            persona = self.persona(x)
            cid = self.t.crear("NewContribution", x, {"workId": wid, "contributorId": persona})
            inf.reg(grupo, "Contribución " + str(x["contributionOrdinal"]), "OK", cid, x["fullName"], x["contributionType"])
            for b in x.get("biographies", []):
                self.t.crear("NewBiography", b, {"contributionId": cid})
            for a in x.get("affiliations", []):
                inst = self.institucion(a["institution"])
                self.t.crear("NewAffiliation", a, {"contributionId": cid, "institutionId": inst})

        # --- 3. FINANCIAMIENTO ---
        for n, x in enumerate(w.get("fundings", []), 1):
            inst = self.institucion(x["institution"])
            inf.reg(grupo, "Financiamiento " + str(n), "OK", self.t.crear("NewFunding", x, {"workId": wid, "institutionId": inst}),
                    x["institution"].get("institutionName", ""))

        # --- 4. PUBLICACIONES Y SUS UBICACIONES ---
        for x in w.get("publications", []):
            pid = self.t.crear("NewPublication", x, ids)
            inf.reg(grupo, "Publicación " + x["publicationType"], "OK", pid, x.get("isbn") or "")
            for u in x.get("locations", []):
                self.t.crear("NewLocation", u, {"publicationId": pid})
            if x.get("prices"):
                inf.reg(grupo, "Precios " + x["publicationType"], "AVISO", str(len(x["prices"])), "", "los precios todavía no se envían")

        # --- 5. REFERENCIAS ---
        # UNA FILA POR OBRA EN EL INFORME, NO UNA POR REFERENCIA: UN LIBRO
        # PUEDE TENER CIENTOS
        referencias = w.get("references", [])
        for x in referencias:
            self.t.crear("NewReference", x, ids)
        if referencias:
            inf.reg(grupo, "Referencias", "OK", str(len(referencias)), "",
                    "con DOI: " + str(sum(1 for x in referencias if x.get("doi"))))

    # ============================================
    # Función   : persona
    # Propósito : El contributorId de una contribución. Con ORCID, el de
    #             Thoth (único en todo Thoth) o uno nuevo; sin ORCID, el que
    #             anotó el registro por el nombre completo o uno nuevo. Nunca
    #             se ata a otra persona de Thoth por el nombre: puede ser otra
    # Parámetros: x As dict — la contribución
    # Retorna   : str — contributorId
    # ============================================
    def persona(self, x):
        # --- 1. YA RESUELTA EN ESTE ENVÍO ---
        orcid = (x.get("contributor") or {}).get("orcid")
        clave = "orcid:" + orcid if orcid else "nombre:" + x["fullName"]
        if clave in self.personas:
            return self.personas[clave]

        # --- 2. POR ORCID ---
        if orcid:
            hallados = self.t.pedir("query($o: [Orcid!]!) { contributorsByOrcids(orcids: $o) { contributorId orcid } }",
                                    {"o": [orcid]})["contributorsByOrcids"]
            if hallados:
                self.personas[clave] = hallados[0]["contributorId"]
                return self.personas[clave]

        # --- 3. SIN ORCID: EL REGISTRO, SI LA PERSONA SIGUE EN THOTH ---
        else:
            anterior = self.reg.get(("contribuyente", clave))
            if anterior and self.t.buscar("query($i: Uuid!) { contributor(contributorId: $i) { contributorId } }",
                                          {"i": anterior}, "contributor"):
                self.personas[clave] = anterior
                return anterior

        # --- 4. NUEVA ---
        datos = {"firstName": x.get("firstName"), "lastName": x["lastName"], "fullName": x["fullName"],
                 "orcid": orcid, "website": (x.get("contributor") or {}).get("website")}
        tid = self.t.crear("NewContributor", datos, {})
        if not orcid:
            self.inf.anotar("contribuyente", clave, tid, "alta")
        self.inf.reg("Personas", x["fullName"], "OK", tid, orcid or "sin ORCID", "creada")
        self.personas[clave] = tid
        return tid

    # ============================================
    # Función   : institucion
    # Propósito : El institutionId: por ROR o por Funder ID (únicos en
    #             Thoth), con el nombre de Thoth; sin ninguno, por el registro
    #             o por el nombre exacto; si no está, una nueva
    # Parámetros: x As dict — la institución del JSON
    # Retorna   : str — institutionId
    # ============================================
    def institucion(self, x):
        # --- 1. YA RESUELTA EN ESTE ENVÍO ---
        ror, doi, nombre = x.get("ror"), x.get("institutionDoi"), x.get("institutionName", "")
        clave = "ror:" + ror if ror else ("doi:" + doi if doi else "nombre:" + nombre)
        if clave in self.instituciones:
            return self.instituciones[clave]

        # --- 2. BUSCAR: POR IDENTIFICADOR O POR NOMBRE EXACTO ---
        # EL filter DE THOTH BUSCA LITERALES SIN DISTINGUIR MAYÚSCULAS EN
        # NOMBRE, ROR Y DOI («NO DEPENDA DE ÉL»): LO HALLADO SE CONFIRMA ACÁ
        buscado = (ror or doi or nombre)
        hallados = self.t.pedir("query($f: String!) { institutions(filter: $f, limit: 50) { institutionId institutionName ror institutionDoi } }",
                                {"f": buscado.rsplit("/", 1)[-1] if (ror or doi) else nombre})["institutions"]
        for h in hallados:
            if (ror and h.get("ror") == ror) or (not ror and doi and (h.get("institutionDoi") or "").lower() == doi.lower()) \
               or (not ror and not doi and h["institutionName"].strip().lower() == nombre.strip().lower()):
                self.instituciones[clave] = h["institutionId"]
                return h["institutionId"]

        # --- 3. EL REGISTRO ---
        anterior = self.reg.get(("institucion", clave))
        if anterior and self.t.buscar("query($i: Uuid!) { institution(institutionId: $i) { institutionId } }",
                                      {"i": anterior}, "institution"):
            self.instituciones[clave] = anterior
            return anterior

        # --- 4. NUEVA ---
        tid = self.t.crear("NewInstitution", x, {})
        self.inf.anotar("institucion", clave, tid, "alta")
        self.inf.reg("Instituciones", nombre, "OK", tid, ror or doi or "sin identificador", "creada")
        self.instituciones[clave] = tid
        return tid

    # ============================================
    # Función   : coleccion
    # Propósito : El seriesId: por ISSN entre las de la editorial; si no,
    #             por el registro o por el nombre exacto en la editorial; si
    #             no está, una nueva en el sello (decisión del 15/12)
    # Parámetros: s As dict — la serie del JSON
    # Retorna   : str — seriesId
    # ============================================
    def coleccion(self, s):
        # --- 1. LAS COLECCIONES DE LA EDITORIAL ---
        issns = [i for i in (s.get("issnPrint"), s.get("issnDigital")) if i]
        nombre = s.get("seriesName", "")
        clave = "issn:" + issns[0] if issns else "nombre:" + nombre
        filtro = issns[0] if issns else nombre
        hallados = self.t.pedir("query($f: String!, $p: [Uuid!]) { serieses(filter: $f, publishers: $p, limit: 100) "
                                "{ seriesId seriesName issnPrint issnDigital } }",
                                {"f": filtro, "p": [self.editorial]})["serieses"]

        # --- 2. POR ISSN, O POR NOMBRE SI NO TIENE ---
        for h in hallados:
            propios = {h.get("issnPrint"), h.get("issnDigital")} - {None}
            if (issns and propios & set(issns)) or (not issns and h["seriesName"].strip().lower() == nombre.strip().lower()):
                self.inf.reg("Colecciones", nombre, "OK", h["seriesId"], issns[0] if issns else "sin ISSN", "ya estaba")
                return h["seriesId"]

        # --- 3. EL REGISTRO ---
        anterior = self.reg.get(("coleccion", clave))
        if anterior and self.t.buscar("query($i: Uuid!) { series(seriesId: $i) { seriesId } }", {"i": anterior}, "series"):
            return anterior

        # --- 4. NUEVA EN EL SELLO ---
        # UN ISSN QUE THOTH YA TIENE EN OTRA EDITORIAL HACE FALLAR EL ALTA
        # (ÚNICO EN TODO THOTH): EL ERROR LLEGA CON SU MENSAJE
        tid = self.t.crear("NewSeries", s, {"imprintId": self.sello})
        self.inf.anotar("coleccion", clave, tid, "alta")
        self.inf.reg("Colecciones", nombre, "OK", tid, issns[0] if issns else "sin ISSN", "creada")
        return tid


# ==============================================================================
# 7. ARCHIVOS AL CDN DE THOTH
# ==============================================================================
# ============================================
# Función   : raiz_proyecto
# Propósito : La carpeta del proyecto, que es la que contiene salidas/thoth/
#             (donde generar_thoth_libro.sh deja el JSON)
# Parámetros: ruta_json As str
# Retorna   : str — la carpeta; "" si el JSON no está en salidas/thoth/
# ============================================
def raiz_proyecto(ruta_json):
    carpeta = os.path.dirname(os.path.abspath(ruta_json))
    if os.path.basename(carpeta) != "thoth" or os.path.basename(os.path.dirname(carpeta)) != "salidas":
        return ""
    return os.path.dirname(os.path.dirname(carpeta))


# ============================================
# Función   : subir_archivo
# Propósito : Sube un archivo al CDN de Thoth en sus tres pasos: pide la
#             sesión (init…), manda el archivo por PUT a la URL firmada con
#             los encabezados que Thoth exige y la cierra
#             (completeFileUpload), que verifica el archivo y lo pasa a su
#             lugar definitivo, armado con el DOI de la obra
# Parámetros: thoth As Thoth; mutacion As str — initFrontcoverFileUpload o
#             initPublicationFileUpload; tipo As str — su tipo de entrada;
#             ids As dict — workId o publicationId; ruta As str;
#             mime As str; extension As str
# Retorna   : str — la URL del archivo en el CDN
# ============================================
def subir_archivo(thoth, mutacion, tipo, ids, ruta, mime, extension):
    # --- 1. EL SHA-256, QUE THOTH COMPARA AL RECIBIR ---
    suma = hashlib.sha256()
    with open(ruta, "rb") as h:
        for bloque in iter(lambda: h.read(1024 * 1024), b""):
            suma.update(bloque)
    datos = dict(ids, declaredMimeType=mime, declaredExtension=extension, declaredSha256=suma.hexdigest())

    # --- 2. LA SESIÓN DE SUBIDA ---
    sesion = thoth.pedir("mutation($d: " + tipo + "!) { " + mutacion + "(data: $d) { fileUploadId uploadUrl "
                         "uploadHeaders { name value } } }", {"d": datos})[mutacion]

    # --- 3. EL ARCHIVO, POR PUT A LA URL FIRMADA ---
    # LA URL FIRMADA LLEVA SU PROPIA AUTORIZACIÓN: EL TOKEN DE THOTH NO VA
    encabezados = {x["name"]: x["value"] for x in sesion["uploadHeaders"]}
    encabezados["Content-Length"] = str(os.path.getsize(ruta))
    with open(ruta, "rb") as h:
        pedido = urllib.request.Request(sesion["uploadUrl"], data=h, method="PUT", headers=encabezados)
        try:
            with urllib.request.urlopen(pedido, timeout=600) as r:
                r.read()
        except urllib.error.HTTPError as e:
            raise ErrorThoth("la subida respondió HTTP " + str(e.code) + ": " + e.read().decode("utf-8", "replace")[:300])
        except (urllib.error.URLError, TimeoutError, OSError) as e:
            raise ErrorThoth("la subida no llegó: " + str(e))

    # --- 4. EL CIERRE ---
    hecho = thoth.pedir("mutation($d: CompleteFileUpload!) { completeFileUpload(data: $d) { cdnUrl } }",
                        {"d": {"fileUploadId": sesion["fileUploadId"]}})
    return hecho["completeFileUpload"]["cdnUrl"]


# ============================================
# Función   : archivo_valido
# Propósito : Lo que se controla antes de pedir la sesión: que el archivo
#             exista, que la extensión sea la que Thoth acepta y que el
#             tamaño esté dentro de sus límites
# Parámetros: ruta As str; extensiones As tuple; limite As str — tapa o
#             publicacion
# Retorna   : str — "" si sirve; si no, el motivo
# ============================================
def archivo_valido(ruta, extensiones, limite):
    if ruta == "" or not os.path.isfile(ruta):
        return "no está el archivo"
    if os.path.splitext(ruta)[1].lower().lstrip(".") not in extensiones:
        return "Thoth solo acepta " + " o ".join(extensiones)
    minimo, maximo = LIMITES[limite]
    tam = os.path.getsize(ruta)
    if tam < minimo or tam > maximo:
        return "pesa " + str(tam) + " bytes; Thoth acepta de " + str(minimo) + " a " + str(maximo)
    return ""


# ============================================
# Función   : tapa
# Propósito : Sube la tapa del libro: el archivo que nombra gbpTapa, el
#             mismo de la URL de tapa y del EPUB. Thoth reemplaza coverUrl
#             por la del CDN. Un problema no corta: queda la URL
# Parámetros: thoth As Thoth; obra As dict; libro As str — workId;
#             raiz As str — carpeta del proyecto; inf As Informe;
#             reintento As str — qué hacer si falla
# Retorna   : bool — True si Thoth respondió que el sello no tiene
#             almacenamiento (los demás archivos tampoco pueden subir)
# ============================================
def tapa(thoth, obra, libro, raiz, inf, reintento):
    # --- 1. LO QUE SE CONTROLA SIN THOTH ---
    if not obra.get("doi"):
        inf.reg("Libro", "Tapa", "AVISO", "sin DOI", "", "Thoth guarda los archivos con el DOI de la obra: la tapa queda por URL")
        return False
    relativa = obra.get("gbpTapa") or ""
    if relativa == "" or raiz == "":
        inf.reg("Libro", "Tapa", "AVISO", relativa or "sin tapa en el canónico", "",
                "no se encontró el archivo de la tapa: queda por URL")
        return False
    ruta = os.path.join(raiz, relativa)
    motivo = archivo_valido(ruta, ("jpg", "jpeg"), "tapa")
    if motivo:
        inf.reg("Libro", "Tapa", "AVISO", relativa, "JPEG", motivo + ": queda por URL")
        return False

    # --- 2. LA SUBIDA ---
    try:
        url = subir_archivo(thoth, "initFrontcoverFileUpload", "NewFrontcoverFileUpload", {"workId": libro},
                            ruta, "image/jpeg", os.path.splitext(ruta)[1].lower().lstrip("."))
    except ErrorThoth as e:
        # SELLO SIN ALMACENAMIENTO: NO ES UNA FALLA DEL ENVÍO NI SE ARREGLA
        # REINTENTANDO; LA TAPA SIGUE POR URL
        if SIN_ALOJAMIENTO in str(e):
            inf.reg("Libro", "Tapa", "AVISO", "sello sin almacenamiento", "", AVISO_ALOJAMIENTO + ": la tapa queda por URL")
            return True
        inf.reg("Libro", "Tapa", "ERROR", str(e)[:300], "", "la tapa no subió; " + reintento)
        return False
    inf.reg("Libro", "Tapa", "OK", url, relativa, "subida al CDN de Thoth")
    return False


# ============================================
# Función   : subir
# Propósito : Modo subir: la tapa, el PDF de pantalla y el EPUB del libro ya
#             enviado, al CDN de Thoth. Cada archivo va a su publicación; si
#             el libro no la tiene (el JSON la arma solo con URL de descarga
#             o ISBN), se crea con el ISBN que corresponde (SC-126). Thoth
#             hace canónica la ubicación de su CDN
# Parámetros: thoth As Thoth; obra As dict; registro As dict;
#             inf As Informe; id_libro As str; raiz As str; rutas As dict —
#             PDF y EPUB → ruta ("" si no hay)
# Retorna   : None
# ============================================
def subir(thoth, obra, registro, inf, id_libro, raiz, rutas):
    # --- 1. EL LIBRO ENVIADO ---
    libro = registro.get(("obra", "libro:" + id_libro))
    if not libro:
        inf.reg("Subir", "Libro", "ERROR", "no enviado", "", "primero «Enviar»: los archivos van a un libro que ya está en Thoth")
        return
    w = thoth.buscar("query($i: Uuid!) { work(workId: $i) { workId workStatus doi imprint { publisherId } "
                     "publications { publicationId publicationType } } }", {"i": libro}, "work")
    if w is None:
        inf.reg("Subir", "Libro", "ERROR", libro, "", "estaba anotado pero ya no está en Thoth: vuelva a enviar")
        return
    inf.reg("Subir", "Libro", "OK", libro, w["workStatus"])

    # --- 2. PERMISO Y DOI ---
    datos = thoth.pedir("query { me { publisherContexts { publisher { publisherId } permissions { cdnWrite } } } }")
    cdn = any(pc["publisher"]["publisherId"] == w["imprint"]["publisherId"] and (pc.get("permissions") or {}).get("cdnWrite")
              for pc in datos["me"]["publisherContexts"])
    if not cdn:
        inf.reg("Subir", "Permiso", "ERROR", "sin cdnWrite", "cdnWrite",
                "la cuenta no puede subir archivos (Thoth Oasis): quedan por URL de la editorial")
        return
    if not w.get("doi"):
        inf.reg("Subir", "DOI", "ERROR", "sin DOI", "", "Thoth guarda los archivos con el DOI de la obra")
        return

    # --- 3. LA TAPA ---
    # SI EL SELLO NO TIENE ALMACENAMIENTO, EL PDF Y EL EPUB TAMPOCO SUBEN: NO
    # SE INTENTAN, ASÍ NO SE CREAN PUBLICACIONES QUE QUEDARÍAN VACÍAS
    if tapa(thoth, obra, libro, raiz, inf, "vuelva a intentar"):
        inf.reg("Subir", "Almacenamiento", "ERROR", "sello sin almacenamiento", "", AVISO_ALOJAMIENTO + ": no se subió ningún archivo")
        return

    # --- 4. EL PDF DE PANTALLA Y EL EPUB ---
    isbns = {p["publicationType"]: p.get("isbn") for p in obra.get("publications", [])}
    impreso = isbns.get("PAPERBACK") or isbns.get("HARDBACK")
    for formato in ("PDF", "EPUB"):
        mime, extension = FORMATOS[formato]
        motivo = archivo_valido(rutas[formato], (extension,), "publicacion")
        if motivo:
            inf.reg("Archivo " + formato, "Archivo", "AVISO", os.path.basename(rutas[formato]) or "ninguno", "", motivo + ": no se sube")
            continue
        # LA PUBLICACIÓN DEL FORMATO: LA QUE ENVIÓ EL JSON O UNA NUEVA
        pid = next((p["publicationId"] for p in w["publications"] if p["publicationType"] == formato), None)
        if pid is None:
            # EL PDF COMPARTE EL ISBN DEL IMPRESO; EL EPUB LLEVA EL SUYO (SC-126)
            isbn = isbns.get(formato) or (impreso if formato == "PDF" else None)
            pid = thoth.crear("NewPublication", {"publicationType": formato, "isbn": isbn}, {"workId": libro})
            inf.reg("Archivo " + formato, "Publicación", "INFO", pid, isbn or "sin ISBN", "creada para alojar el archivo")
        try:
            url = subir_archivo(thoth, "initPublicationFileUpload", "NewPublicationFileUpload", {"publicationId": pid},
                                rutas[formato], mime, extension)
        except ErrorThoth as e:
            # SELLO SIN ALMACENAMIENTO (SIN TAPA QUE LO DETECTARA ANTES): EL
            # OTRO FORMATO TAMPOCO SUBIRÍA
            if SIN_ALOJAMIENTO in str(e):
                inf.reg("Subir", "Almacenamiento", "ERROR", "sello sin almacenamiento", "", AVISO_ALOJAMIENTO + ": no se subió ningún archivo")
                return
            inf.reg("Archivo " + formato, "Subida", "ERROR", str(e)[:300], "", "no se subió; vuelva a intentar")
            continue
        inf.reg("Archivo " + formato, "Subida", "OK", url, os.path.basename(rutas[formato]),
                "ubicación canónica en Thoth; el texto completo ya es público en el CDN")


# ============================================
# Función   : etiqueta
# Propósito : El nombre de una pieza en el informe: orden y título corto
# Parámetros: r As dict — la relación
# Retorna   : str
# ============================================
def etiqueta(r):
    titulos = [t for t in r["relatedWork"].get("titles", []) if t.get("canonical")]
    titulo = titulos[0]["title"] if titulos else "(sin título)"
    return "%02d %s" % (r.get("relationOrdinal", 0), titulo[:40])


# ==============================================================================
# 8. MODO borrar
# ==============================================================================
# ============================================
# Función   : borrar
# Propósito : Borra las obras del libro que anotó el registro, las piezas
#             primero; antes de borrar nada, confirma que todas siguen
#             FORTHCOMING
# Parámetros: thoth As Thoth; registro As dict; inf As Informe;
#             id_libro As str
# Retorna   : None
# ============================================
def borrar(thoth, registro, inf, id_libro):
    # --- 1. LO ANOTADO DE ESTE LIBRO ---
    clave_libro = "libro:" + id_libro
    obras = [(c, t) for (tipo, c), t in registro.items()
             if tipo == "obra" and (c == clave_libro or c.startswith(clave_libro + "/"))]
    if not obras:
        inf.reg("Borrar", "Registro", "INFO", "nada anotado", "", "no hay obras de este libro en esta instancia")
        return
    # LAS PIEZAS ANTES QUE EL LIBRO
    obras.sort(key=lambda ct: (ct[0] == clave_libro, ct[0]))

    # --- 2. PREVIO: TODAS FORTHCOMING ---
    vivas = []
    for clave, tid in obras:
        w = thoth.buscar("query($i: Uuid!) { work(workId: $i) { workId workStatus } }", {"i": tid}, "work")
        if w is None:
            inf.anotar("obra", clave, tid, "baja")
            inf.reg("Borrar", clave, "AVISO", tid, "", "ya no estaba en Thoth: se quita del registro")
        elif w["workStatus"] != "FORTHCOMING":
            inf.reg("Borrar", clave, "ERROR", w["workStatus"], "FORTHCOMING", "una obra publicada no se borra: no se borró nada")
        else:
            vivas.append((clave, tid))
    if inf.errores:
        return

    # --- 3. BORRAR ---
    for clave, tid in vivas:
        thoth.pedir("mutation($i: Uuid!) { deleteWork(workId: $i) { workId } }", {"i": tid})
        inf.anotar("obra", clave, tid, "baja")
        inf.reg("Borrar", clave, "OK", tid, "", "borrada")
    envio = registro.get(("envio", clave_libro))
    if envio:
        inf.anotar("envio", clave_libro, envio, "baja")
    inf.reg("Borrar", "Lo que queda", "INFO", "", "",
            "las personas, instituciones y colecciones creadas quedan en Thoth: las pueden usar otros libros")


# ==============================================================================
# 9. PRINCIPAL
# ==============================================================================
# ============================================
# Función   : main
# Propósito : Lee los argumentos y la configuración y corre el modo
# Parámetros: (argv)
# Retorna   : int — 0, 1 o 2 (ver encabezado)
# ============================================
def main():
    # --- 1. ARGUMENTOS ---
    if len(sys.argv) < 6 or sys.argv[1] not in ("sellos", "comprobar", "enviar", "borrar", "subir"):
        sys.stderr.write("Uso: enviar_thoth.py sellos|comprobar|enviar|borrar JSON REGISTRO DIARIO ID_LIBRO [SELLO]\n"
                         "     enviar_thoth.py subir JSON REGISTRO DIARIO ID_LIBRO PDF EPUB\n")
        return 2
    modo, ruta_json, ruta_registro, ruta_diario, id_libro = sys.argv[1:6]
    sello = sys.argv[6] if len(sys.argv) > 6 and modo == "enviar" else ""
    if modo == "enviar" and sello == "":
        sys.stderr.write("enviar necesita el sello (imprintId).\n")
        return 2
    rutas = {}
    if modo == "subir":
        if len(sys.argv) < 8:
            sys.stderr.write("subir necesita las rutas del PDF y del EPUB («-» si no hay).\n")
            return 2
        rutas = {"PDF": "" if sys.argv[6] == "-" else sys.argv[6], "EPUB": "" if sys.argv[7] == "-" else sys.argv[7]}

    # --- 2. CONFIGURACIÓN Y JSON ---
    try:
        instancia, url, token = leer_conf()
    except SystemExit as e:
        sys.stderr.write(str(e) + "\n")
        return 2
    obra = {}
    if modo in ("comprobar", "enviar", "subir"):
        try:
            with open(ruta_json, encoding="utf-8") as h:
                obra = json.load(h)
        except (OSError, ValueError) as e:
            sys.stderr.write("No se pudo leer " + ruta_json + ": " + str(e) + "\n")
            return 2

    inf = Informe(os.path.basename(ruta_json), ruta_diario)
    inf.instancia = instancia
    thoth = Thoth(url, token)
    registro = leer_registro(ruta_registro, instancia)
    inf.reg("Conexión", "Instancia", "INFO", instancia, url)

    # --- 3. EL MODO ---
    # UN ErrorThoth CORTA: LO QUE SE CREÓ HASTA AHÍ YA ESTÁ EN EL DIARIO
    try:
        if modo == "sellos":
            sellos(thoth, inf)
        elif modo == "comprobar":
            comprobar(thoth, obra, inf)
        elif modo == "borrar":
            borrar(thoth, registro, inf, id_libro)
        elif modo == "subir":
            subir(thoth, obra, registro, inf, id_libro, raiz_proyecto(ruta_json), rutas)
        else:
            envio = Envio(thoth, obra, registro, inf, id_libro, sello)
            envio.raiz = raiz_proyecto(ruta_json)
            if envio.previo():
                envio.enviar()
    except ErrorThoth as e:
        detalle = "quedó a medias: «Borrar lo enviado» y volver a enviar" if modo == "enviar" else ""
        inf.reg("Conexión", "Thoth respondió", "ERROR", str(e)[:300], "", detalle)
    except (KeyError, TypeError) as e:
        inf.reg("Conexión", "Respuesta inesperada", "ERROR", repr(e)[:300], "", "el JSON o la respuesta de Thoth no tienen la forma esperada")

    return 1 if inf.errores else 0


if __name__ == "__main__":
    sys.exit(main())
