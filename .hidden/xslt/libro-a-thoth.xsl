<?xml version="1.0" encoding="UTF-8"?>
<!--
  ============================================================================
  libro-a-thoth.xsl — gbpublisher
  ============================================================================
  LA SALIDA THOTH DEL LIBRO: UN JSON CON LA FORMA DE json::thoth (LA OBRA
  SERIALIZADA QUE PRODUCE EL EXPORTADOR DE THOTH, thoth-export-server,
  src/json/json_thoth.rs, v1.19.0). THOTH NO HACE IMPORTADOR (13/12/2026):
  EL JSON SE VALIDA Y engine/enviar_thoth.py LO RECORRE Y LO ENVÍA POR LA
  API GRAPHQL, SIEMPRE COMO FORTHCOMING (SC-124). LO VALIDADO ES LO ENVIADO.
  AGREGADOS QUE NO SON DE THOTH Y EL ENVÍO NO MANDA: gbpPieza EN CADA
  RELACIÓN, LA CLAVE LOCAL DE LA PIEZA, Y gbpTapa EN EL LIBRO, EL ARCHIVO DE
  LA TAPA QUE SE SUBE AL CDN SI LA CUENTA TIENE cdnWrite.

  DECISIONES DE ALBERTO (12/12/2026):
    - MOLDE SC-108: EL CONTENIDO SALE DEL CANÓNICO ENSAMBLADO; ESTA MISMA HOJA
      TIENE LA PLANTILLA «verificar», QUE EL SCRIPT CORRE ANTES PARA FRENAR O
      AVISAR. HOY NO HAY VOLCADO: NINGÚN DATO PROPIO DE THOTH SE GUARDA EN LA
      BASE. CUANDO SE GUARDE (EL IMPRINT), ENTRA POR UN VOLCADO COMO EL DE
      CROSSREF;
    - LA FORMA DE json::thoth: LA OBRA ANIDADA, LOS CÓDIGOS DE THOTH, SIN
      UUID (LOS ASIGNA THOTH). DOS AGREGADOS EN relatedWork, QUE json::thoth
      NO TRAE Y UN CAPÍTULO NECESITA PARA CREARSE: workType Y subjects;
    - EL AUTOR CORPORATIVO SIGUE COMO ESTÁ EN gbpublisher: SOLO ACÁ SE ESCRIBE
      COMO CONTRIBUCIÓN (lastName = fullName = EL NOMBRE), CON AVISO;
    - LAS PIEZAS, POR TIPO Y CON AUTORÍA (REVISADO EL 13/12/2026, VER
      tipos-fuera Y tipos-con-identidad); COMO HIJOS (HAS_CHILD) EN EL ORDEN
      DEL LIBRO. EL CANÓNICO NO TIENE PARTES: VAN TODAS AL MISMO NIVEL;
    - LAS PARTES VIENEN DEL MANIFIESTO (<partes> E id_parte, 15/12/2026) Y
      SOLO VAN AL SUMARIO (toc), NO COMO OBRAS (TOBY, 13/12/2026).

  CORRESPONDENCIAS:
    tipo-libro       obra_colectiva, compilacion, actas → EDITED_BOOK;
                     manual → TEXTBOOK; monografia, traduccion, referencia →
                     MONOGRAPH
    estado           en_preparacion → FORTHCOMING; publicado, agotado →
                     ACTIVE; descatalogado → WITHDRAWN (THOTH PIDE LA FECHA
                     DE RETIRO, QUE gbpublisher NO GUARDA: AVISO)
    roles            author → AUTHOR; editor (CON CUALQUIER role) → EDITOR,
                     MENOS collaborator → CONTRIBUTIONS_BY; translator →
                     TRANSLATOR; graphicdesigner (ILUSTRADOR) → ILLUSTRATOR;
                     prologuista-externo → FOREWORD_BY; director-coleccion NO
                     VA (THOTH NO TIENE EL ROL; AVISO)
    idiomas          BCP 47 → ISO 639-2/B EN MAYÚSCULAS (LanguageCode) CON LA
                     TABLA DE numero-a-doaj.xsl; → LocaleCode EN MAYÚSCULAS
                     CON «_» (es-AR → ES_AR), CONTRA LA LISTA DE THOTH
    resúmenes        EL resumen PRINCIPAL → LONG canónico; LOS TRADUCIDOS →
                     LONG NO canónicos; descripcion → SHORT (≤ 350, FRENO)
    lugar            CIUDAD Y PAÍS DE LA PRIMERA EDITORIAL
    tapa             url-libro + assets/media/ + EL ARCHIVO (LA CONVENCIÓN DE
                     docbook-to-html.xsl)
    capítulo         landingPage = url-libro + h-{nombre_archivo}.html (LA
                     MISMA DE CROSSREF, F4); idioma-capitulo E idioma-original
                     (ESQUEMA 2.9.0) → ORIGINAL O TRANSLATED_FROM/INTO
    publicaciones    UN ISBN POR FORMATO (ESQUEMA 2.11.0, LA REGLA DE LA
                     CÁMARA DEL LIBRO): PAPERBACK O HARDBACK (SEGÚN
                     encuadernacion) Y PDF CON EL ISBN DEL IMPRESO, QUE
                     COMPARTEN; EPUB CON EL SUYO; HTML SIN ISBN. THOTH v1.19.0
                     NO EXIGE ISBN ÚNICO (publication_isbn_idx NO ES UNIQUE):
                     EL COMPARTIDO VA CON AVISO

    referencias     (ALBERTO Y TOBY, 15/12/2026) EL TEXTO COMPLETO EN EL
                     ESTILO DEL LIBRO, TAL COMO LO IMPRIMIÓ biblatex EN LA
                     PASADA DE PANTALLA (citas.html, SC-57; SIN CSL), EN
                     unstructuredCitation, Y EL DOI DE LA ENTRADA CUANDO LO
                     TIENE. BIBLIOGRAFÍA POR CAPÍTULO: CADA PIEZA LAS SUYAS;
                     CONSOLIDADA: TODAS EN EL LIBRO. EL PARÁMETRO bib_dir ES LA
                     CARPETA DE ESA PASADA (LA ELIGE generar_thoth_libro.sh);
                     «verificar» FRENA SI LAS CITAS DEL CANÓNICO Y LAS
                     ENTRADAS DE citas.html NO SON LAS MISMAS

  PENDIENTE: PRECIOS Y UBICACIONES DEL IMPRESO. THEMA/BISAC (2.10.0), EL ISBN
  POR FORMATO (2.11.0), EL FINANCIAMIENTO (2.12.0) Y LAS REFERENCIAS YA ESTÁN.

  ENTRADA: EL CANÓNICO ENSAMBLADO (jats/c-libro-{base}.xml). EL MANIFIESTO
  LLEGA COMO PARÁMETRO (URI). LA SALIDA ES TEXTO: xml-to-json() SOBRE LA
  REPRESENTACIÓN XML DE JSON DE XPath 3.1, QUE CONSERVA EL ORDEN DE LAS
  CLAVES (UN map NO LO CONSERVA).
  ============================================================================
-->
<xsl:stylesheet version="3.0"
    xmlns:xsl="http://www.w3.org/1999/XSL/Transform"
    xmlns:xs="http://www.w3.org/2001/XMLSchema"
    xmlns:xlink="http://www.w3.org/1999/xlink"
    xmlns:db="http://docbook.org/ns/docbook"
    xmlns:fn="http://www.w3.org/2005/xpath-functions"
    xmlns:array="http://www.w3.org/2005/xpath-functions/array"
    xmlns:gbt="urn:gbpublisher:thoth"
    xmlns:gbc="urn:gbpublisher:codigo"
    xmlns:gbct="urn:gbpublisher:citas"
    xmlns:map="http://www.w3.org/2005/xpath-functions/map"
    xmlns:gbre="urn:gbpublisher:referencia"
    exclude-result-prefixes="xs xlink db fn array gbt gbc gbct map gbre">

  <xsl:output method="text" encoding="UTF-8"/>
  <xsl:output name="texto" method="text" encoding="UTF-8"/>

  <!-- LA LECTURA DE citas.html ES LA MISMA DE LAS HOJAS DE HTML Y EPUB
       (SC-57): LAS MISMAS ENTRADAS, EN EL MISMO ORDEN, UNIDAS POR LA MISMA
       CLAVE. cita-fragmentos.xsl DECLARA bib_dir -->
  <xsl:include href="codigo-comun.xsl"/>
  <xsl:include href="cita-comun.xsl"/>
  <xsl:include href="cita-fragmentos.xsl"/>
  <!-- LOS CAMPOS DE CADA REFERENCIA: LA MISMA CORRESPONDENCIA QUE USA
       libro-a-crossref.xsl (TARJETA DEL 17/12/2026) -->
  <xsl:include href="cita-estructurada-comun.xsl"/>

  <!-- EL MANIFIESTO DEL LIBRO, COMO URI file://. LO PIDEN «verificar», LA
       RAÍZ Y «comprobar»; «validar» SOLO LEE EL JSON -->
  <xsl:param name="manifiesto" as="xs:string" select="''"/>
  <!-- LA HORA DE LA CORRIDA EN UTC, AAAA-MM-DDThh:mm:ssZ (jsonGeneratedAt) -->
  <xsl:param name="generado" as="xs:string" select="''"/>
  <!-- EL ESTILO DE CITA DE LA PASADA DE citas.html (\estandar): DICE SI LAS
       ENTRADAS LLEVAN ETIQUETA [n] (gbct:estilo-numerico) -->
  <xsl:param name="estilo_cita" as="xs:string" select="''"/>

  <!-- cita-fragmentos.xsl LA EXIGE PARA COMPILAR. EN UNA REFERENCIA NO HAY
       CITAS: SI APARECE UN ENLACE DE CITA, citas.html NO ES EL ESPERADO -->
  <xsl:template name="gbct:enlace-cita">
    <xsl:param name="rid" as="xs:string"/>
    <xsl:param name="contenido"/>
    <xsl:message terminate="yes">[libro-a-thoth] una entrada de citas.html trae un enlace de cita (<xsl:value-of select="$rid"/>)</xsl:message>
  </xsl:template>

  <xsl:variable name="book" select="/db:book"/>
  <xsl:variable name="info" select="$book/db:info"/>
  <xsl:variable name="manif" select="doc($manifiesto)/manifiesto-libro"/>

  <!-- QUÉ PIEZAS VAN (DECISIÓN 7, REVISADA EL 13/12/2026 CON EL CRITERIO DE
       THOTH: VA LO QUE TIENE CONTENIDO E IDENTIDAD PROPIOS; LAS DEDICATORIAS,
       LOS AGRADECIMIENTOS SIN AUTOR Y LOS DIVISORES LLEGAN A CROSSREF, OAPEN Y
       LOS CATÁLOGOS COMO ÍTEMS SIN CONTENIDO). LAS PARTES NO SON PIEZAS: VAN AL toc (gbt:toc).
       tipos-fuera: NUNCA VAN. tipos-con-identidad: SOLO CON AUTORÍA O DOI
       PROPIOS. EL RESTO DE LOS TIPOS (capitulo, prologo, introduccion,
       apendice...) VA SIEMPRE -->
  <xsl:variable name="tipos-fuera" select="('portadilla', 'portada', 'creditos', 'colofon', 'dedicatoria',
      'lista_figuras', 'lista_tablas', 'lista_abreviaturas', 'indice_onomastico', 'indice_concepto', 'indice_autores')"/>
  <xsl:variable name="tipos-con-identidad" select="('agradecimientos', 'sobre_autores', 'nota_traductor', 'nota_editor',
      'glosario', 'bibliografia', 'cronologia', 'otro')"/>

  <!-- TODAS LAS PIEZAS: LOS ELEMENTOS CON xml:id cap-<id> (EL MISMO PATRÓN QUE
       libro-a-crossref.xsl); LAS QUE VAN, SEGÚN gbt:va -->
  <xsl:variable name="todas" select="$book//*[matches(@xml:id, '^cap-[0-9]+$')]"/>
  <xsl:variable name="piezas" select="$todas[gbt:va(.)]"/>

  <xsl:variable name="url-libro" select="normalize-space($info/db:bibliomisc[@role = 'url-libro'][1])"/>
  <xsl:variable name="doi-libro" select="gbt:doi($info/db:biblioid[@class = 'doi'][1])"/>
  <xsl:variable name="estado" select="gbt:estado(normalize-space($info/db:bibliomisc[@role = 'estado-publicacion'][1]))"/>
  <xsl:variable name="fecha" select="normalize-space($info/db:pubdate[@role = 'completa'][1])"/>
  <xsl:variable name="licencia" select="normalize-space(($info/db:legalnotice[@role = 'licencia']//db:link/@xlink:href)[1])"/>

  <!-- ISO 639-1 → ISO 639-2/B. COPIA DE $gbd:iso639 DE numero-a-doaj.xsl
       (LISTA DE LA LIBRARY OF CONGRESS, 15/11/2026). LOS 183 CÓDIGOS ESTÁN
       EN LanguageCode DE THOTH v1.19.0 (thoth-api/src/model/language,
       VERIFICADO EL 12/12/2026) -->
  <xsl:variable name="gbt:iso639" as="map(xs:string, xs:string)" select="map {
    'aa': 'aar',
    'ab': 'abk',
    'ae': 'ave',
    'af': 'afr',
    'ak': 'aka',
    'am': 'amh',
    'an': 'arg',
    'ar': 'ara',
    'as': 'asm',
    'av': 'ava',
    'ay': 'aym',
    'az': 'aze',
    'ba': 'bak',
    'be': 'bel',
    'bg': 'bul',
    'bi': 'bis',
    'bm': 'bam',
    'bn': 'ben',
    'bo': 'tib',
    'br': 'bre',
    'bs': 'bos',
    'ca': 'cat',
    'ce': 'che',
    'ch': 'cha',
    'co': 'cos',
    'cr': 'cre',
    'cs': 'cze',
    'cu': 'chu',
    'cv': 'chv',
    'cy': 'wel',
    'da': 'dan',
    'de': 'ger',
    'dv': 'div',
    'dz': 'dzo',
    'ee': 'ewe',
    'el': 'gre',
    'en': 'eng',
    'eo': 'epo',
    'es': 'spa',
    'et': 'est',
    'eu': 'baq',
    'fa': 'per',
    'ff': 'ful',
    'fi': 'fin',
    'fj': 'fij',
    'fo': 'fao',
    'fr': 'fre',
    'fy': 'fry',
    'ga': 'gle',
    'gd': 'gla',
    'gl': 'glg',
    'gn': 'grn',
    'gu': 'guj',
    'gv': 'glv',
    'ha': 'hau',
    'he': 'heb',
    'hi': 'hin',
    'ho': 'hmo',
    'hr': 'hrv',
    'ht': 'hat',
    'hu': 'hun',
    'hy': 'arm',
    'hz': 'her',
    'ia': 'ina',
    'id': 'ind',
    'ie': 'ile',
    'ig': 'ibo',
    'ii': 'iii',
    'ik': 'ipk',
    'io': 'ido',
    'is': 'ice',
    'it': 'ita',
    'iu': 'iku',
    'ja': 'jpn',
    'jv': 'jav',
    'ka': 'geo',
    'kg': 'kon',
    'ki': 'kik',
    'kj': 'kua',
    'kk': 'kaz',
    'kl': 'kal',
    'km': 'khm',
    'kn': 'kan',
    'ko': 'kor',
    'kr': 'kau',
    'ks': 'kas',
    'ku': 'kur',
    'kv': 'kom',
    'kw': 'cor',
    'ky': 'kir',
    'la': 'lat',
    'lb': 'ltz',
    'lg': 'lug',
    'li': 'lim',
    'ln': 'lin',
    'lo': 'lao',
    'lt': 'lit',
    'lu': 'lub',
    'lv': 'lav',
    'mg': 'mlg',
    'mh': 'mah',
    'mi': 'mao',
    'mk': 'mac',
    'ml': 'mal',
    'mn': 'mon',
    'mr': 'mar',
    'ms': 'may',
    'mt': 'mlt',
    'my': 'bur',
    'na': 'nau',
    'nb': 'nob',
    'nd': 'nde',
    'ne': 'nep',
    'ng': 'ndo',
    'nl': 'dut',
    'nn': 'nno',
    'no': 'nor',
    'nr': 'nbl',
    'nv': 'nav',
    'ny': 'nya',
    'oc': 'oci',
    'oj': 'oji',
    'om': 'orm',
    'or': 'ori',
    'os': 'oss',
    'pa': 'pan',
    'pi': 'pli',
    'pl': 'pol',
    'ps': 'pus',
    'pt': 'por',
    'qu': 'que',
    'rm': 'roh',
    'rn': 'run',
    'ro': 'rum',
    'ru': 'rus',
    'rw': 'kin',
    'sa': 'san',
    'sc': 'srd',
    'sd': 'snd',
    'se': 'sme',
    'sg': 'sag',
    'si': 'sin',
    'sk': 'slo',
    'sl': 'slv',
    'sm': 'smo',
    'sn': 'sna',
    'so': 'som',
    'sq': 'alb',
    'sr': 'srp',
    'ss': 'ssw',
    'st': 'sot',
    'su': 'sun',
    'sv': 'swe',
    'sw': 'swa',
    'ta': 'tam',
    'te': 'tel',
    'tg': 'tgk',
    'th': 'tha',
    'ti': 'tir',
    'tk': 'tuk',
    'tl': 'tgl',
    'tn': 'tsn',
    'to': 'ton',
    'tr': 'tur',
    'ts': 'tso',
    'tt': 'tat',
    'tw': 'twi',
    'ty': 'tah',
    'ug': 'uig',
    'uk': 'ukr',
    'ur': 'urd',
    'uz': 'uzb',
    've': 'ven',
    'vi': 'vie',
    'vo': 'vol',
    'wa': 'wln',
    'wo': 'wol',
    'xh': 'xho',
    'yi': 'yid',
    'yo': 'yor',
    'za': 'zha',
    'zh': 'chi',
    'zu': 'zul'
  }"/>

  <!-- LocaleCode DE THOTH v1.19.0 (thoth-api/src/model/locale, serde
       SCREAMING_SNAKE_CASE), GENERADA DEL CÓDIGO FUENTE EL 12/12/2026 -->
  <xsl:variable name="gbt:locales" as="xs:string*" select="(
      'EN', 'AF', 'AF_NA', 'AF_ZA', 'AGQ', 'AGQ_CM', 'AK', 'AK_GH', 'SQ', 'SQ_AL', 'AM', 'AM_ET',
      'AIG', 'AR', 'AR_DZ', 'AR_BH', 'AR_EG', 'AR_IQ', 'AR_JO', 'AR_KW', 'AR_LB', 'AR_LY', 'AR_MA', 'AR_OM',
      'AR_QA', 'AR_SA', 'AR_SD', 'AR_SY', 'AR_TN', 'AR_AE', 'AR001', 'AR_YE', 'HY', 'HY_AM', 'AS', 'AS_IN',
      'AST', 'AST_ES', 'ASA', 'ASA_TZ', 'AZ', 'AZ_CYRL', 'AZ_CYRL_AZ', 'AZ_LATN', 'AZ_LATN_AZ', 'KSF', 'KSF_CM', 'BAH',
      'BM', 'BM_ML', 'BAS', 'BAS_CM', 'EU', 'EU_ES', 'BE', 'BE_BY', 'BEM', 'BEM_ZM', 'BEZ', 'BEZ_TZ',
      'BN', 'BN_BD', 'BN_IN', 'BRX', 'BRX_IN', 'BS', 'BS_BA', 'BR', 'BR_FR', 'BG', 'BG_BG', 'MY',
      'MY_MM', 'CA', 'CA_ES', 'CKB', 'KMR', 'SDH', 'TZM', 'TZM_LATN', 'TZM_LATN_MA', 'CHR', 'CHR_US', 'CGG',
      'CGG_UG', 'ZH', 'ZH_HANS', 'ZH_CN', 'ZH_HANS_CN', 'ZH_HANS_HK', 'ZH_HANS_MO', 'ZH_HANS_SG', 'ZH_HANT', 'ZH_HANT_HK', 'ZH_HANT_MO', 'ZH_HANT_TW',
      'SWC', 'SWC_CD', 'KW', 'KW_GB', 'HR', 'HR_HR', 'CS', 'CS_CZ', 'DA', 'DA_DK', 'DUA', 'DUA_CM',
      'DV', 'NL', 'NL_AW', 'NL_BE', 'NL_CW', 'NL_NL', 'NL_SX', 'EBU', 'EBU_KE', 'EN_AI', 'EN_AS', 'EN_AU',
      'EN_AT', 'EN_BB', 'EN_BE', 'EN_BZ', 'EN_BM', 'EN_BW', 'EN_IO', 'EN_BI', 'EN_CM', 'EN_CA', 'EN_KY', 'EN_CX',
      'EN_CC', 'EN_CK', 'EN_CY', 'EN_DK', 'EN_DG', 'EN_DM', 'EN_EG', 'EN_ER', 'EN_EU', 'EN_FK', 'EN_FJ', 'EN_FI',
      'EN_GM', 'EN_DE', 'EN_GH', 'EN_GI', 'EN_GD', 'EN_GU', 'EN_GG', 'EN_GY', 'EN_HK', 'EN_IN', 'EN_IE', 'EN_IM',
      'EN_IL', 'EN_JM', 'EN_JE', 'EN_KE', 'EN_KI', 'EN_KW', 'EN_LS', 'EN_MO', 'EN_MG', 'EN_MW', 'EN_MY', 'EN_MT',
      'EN_MH', 'EN_MU', 'EN_FM', 'EN_MS', 'EN_NA', 'EN_NR', 'EN_NL', 'EN_NZ', 'EN_NG', 'EN_NU', 'EN_NF', 'EN_MP',
      'EN_NO', 'EN_PA', 'EN_PK', 'EN_PW', 'EN_PG', 'EN_PH', 'EN_PN', 'EN_PR', 'EN_RW', 'EN_WS', 'EN_SA', 'EN_SC',
      'EN_SL', 'EN_SG', 'EN_SX', 'EN_SI', 'EN_SB', 'EN_SS', 'EN_SH', 'EN_KN', 'EN_LC', 'SVC', 'VIC', 'EN_SD',
      'EN_SZ', 'EN_SE', 'EN_CH', 'EN_TZ', 'EN_TK', 'EN_TO', 'EN_TT', 'EN_TV', 'EN_ZA', 'EN_AE', 'EN_UM', 'EN_VI',
      'EN_US_POSIX', 'EN_UG', 'EN_GB', 'EN_US', 'EN_VU', 'EN_ZM', 'EN_ZW', 'EO', 'ET', 'ET_EE', 'EE', 'EE_GH',
      'EE_TG', 'EWO', 'EWO_CM', 'FO', 'FO_FO', 'FIL', 'FIL_PH', 'FI', 'FI_FI', 'FR', 'FR_BE', 'FR_BJ',
      'FR_BF', 'FR_BI', 'FR_CM', 'FR_CA', 'FR_CF', 'FR_TD', 'FR_KM', 'FR_CG', 'FR_CD', 'FR_CI', 'FR_DJ', 'FR_GQ',
      'FR_FR', 'FR_GF', 'FR_GA', 'FR_GP', 'FR_GN', 'FR_LU', 'FR_MG', 'FR_ML', 'FR_MQ', 'FR_YT', 'FR_MC', 'FR_NE',
      'FR_RW', 'FR_RE', 'FR_BL', 'FR_MF', 'FR_MU', 'FR_SN', 'FR_CH', 'FR_TG', 'FF', 'FF_SN', 'GL', 'GL_ES',
      'LAO', 'LG', 'LG_UG', 'KA', 'KA_GE', 'DE', 'DE_AT', 'DE_BE', 'DE_DE', 'DE_LI', 'DE_LU', 'DE_CH',
      'EL', 'EL_CY', 'EL_GR', 'GU', 'GU_IN', 'GUZ', 'GUZ_KE', 'HA', 'HA_LATN', 'HA_LATN_GH', 'HA_LATN_NE', 'HA_LATN_NG',
      'HAW', 'HAW_US', 'HE', 'HE_IL', 'HI', 'HI_IN', 'HU', 'HU_HU', 'IS', 'IS_IS', 'IG', 'IG_NG',
      'SMN', 'SMN_FI', 'ID', 'ID_ID', 'GA', 'GA_IE', 'IT', 'IT_IT', 'IT_CH', 'JA', 'JA_JP', 'DYO',
      'DYO_SN', 'KEA', 'KEA_CV', 'KAB', 'KAB_DZ', 'KL', 'KL_GL', 'KLN', 'KLN_KE', 'KAM', 'KAM_KE', 'KN',
      'KN_IN', 'KAA', 'KK', 'KK_CYRL', 'KK_CYRL_KZ', 'KM', 'KM_KH', 'KI', 'KI_KE', 'RW', 'RW_RW', 'KOK',
      'KOK_IN', 'KO', 'KO_KR', 'KHQ', 'KHQ_ML', 'SES', 'SES_ML', 'NMG', 'NMG_CM', 'KY', 'LAG', 'LAG_TZ',
      'LV', 'LV_LV', 'LIR', 'LN', 'LN_CG', 'LN_CD', 'LT', 'LT_LT', 'LU', 'LU_CD', 'LUO', 'LUO_KE',
      'LUY', 'LUY_KE', 'MK', 'MK_MK', 'JMC', 'JMC_TZ', 'MGH', 'MGH_MZ', 'KDE', 'KDE_TZ', 'MG', 'MG_MG',
      'MS', 'MS_BN', 'MS_MY', 'ML', 'ML_IN', 'MT', 'MT_MT', 'GV', 'GV_GB', 'MR', 'MR_IN', 'MAS',
      'MAS_KE', 'MAS_TZ', 'MER', 'MER_KE', 'MN', 'MFE', 'MFE_MU', 'MUA', 'MUA_CM', 'NAQ', 'NAQ_NA', 'NE',
      'NE_IN', 'NE_NP', 'SE', 'SE_FI', 'SE_NO', 'SE_SE', 'ND', 'ND_ZW', 'NB', 'NB_NO', 'NN', 'NN_NO',
      'NUS', 'NUS_SD', 'NYN', 'NYN_UG', 'OR', 'OR_IN', 'OM', 'OM_ET', 'OM_KE', 'PS', 'PS_AF', 'FA',
      'FA_AF', 'FA_IR', 'PL', 'PL_PL', 'PT', 'PT_AO', 'PT_BR', 'PT_GW', 'PT_MZ', 'PT_PT', 'PT_ST', 'PA',
      'PA_ARAB', 'PA_ARAB_PK', 'PA_GURU', 'PA_GURU_IN', 'RO', 'RO_MD', 'RO_RO', 'RM', 'RM_CH', 'ROF', 'ROF_TZ', 'RN',
      'RN_BI', 'RU', 'RU_MD', 'RU_RU', 'RU_UA', 'RWK', 'RWK_TZ', 'SAQ', 'SAQ_KE', 'SG', 'SG_CF', 'SBP',
      'SBP_TZ', 'SA', 'GD', 'GD_GB', 'SEH', 'SEH_MZ', 'SR', 'SR_CYRL', 'SR_CYRL_BA', 'SR_CYRL_ME', 'SR_CYRL_RS', 'SR_LATN',
      'SR_LATN_BA', 'SR_LATN_ME', 'SR_LATN_RS', 'KSB', 'KSB_TZ', 'SN', 'SN_ZW', 'II', 'II_CN', 'SI', 'SI_LK', 'SK',
      'SK_SK', 'SL', 'SL_SI', 'XOG', 'XOG_UG', 'SO', 'SO_DJ', 'SO_ET', 'SO_KE', 'SO_SO', 'ES', 'ES_AR',
      'ES_BO', 'ES_CL', 'ES_CO', 'ES_CR', 'ES_DO', 'ES_EC', 'ES_SV', 'ES_GQ', 'ES_GT', 'ES_HN', 'ES419', 'ES_MX',
      'ES_NI', 'ES_PA', 'ES_PY', 'ES_PE', 'ES_PR', 'ES_ES', 'ES_US', 'ES_UY', 'ES_VE', 'SW', 'SW_KE', 'SW_TZ',
      'SV', 'SV_FI', 'SV_SE', 'GSW', 'GSW_CH', 'SHI', 'SHI_LATN', 'SHI_LATN_MA', 'SHI_TFNG', 'SHI_TFNG_MA', 'DAV', 'DAV_KE',
      'TG', 'TA', 'TA_IN', 'TA_LK', 'TWQ', 'TWQ_NE', 'MI', 'TE', 'TE_IN', 'TEO', 'TEO_KE', 'TEO_UG',
      'TH', 'TH_TH', 'BO', 'BO_CN', 'BO_IN', 'TI', 'TI_ER', 'TI_ET', 'TO', 'TO_TO', 'TR', 'TK',
      'TR_TR', 'TCH', 'UK', 'UK_UA', 'UR', 'UR_IN', 'UR_PK', 'UG', 'UG_CN', 'UZ', 'UZ_ARAB', 'UZ_ARAB_AF',
      'UZ_CYRL', 'UZ_CYRL_UZ', 'UZ_LATN', 'UZ_LATN_UZ', 'VAI', 'VAI_LATN', 'VAI_LATN_LR', 'VAI_VAII', 'VAI_VAII_LR', 'VAL', 'VAL_ES', 'CA_ES_VALENCIA',
      'VE', 'VE_ZA', 'VI', 'VI_VN', 'VUN', 'VUN_TZ', 'CY', 'CY_GB', 'WO', 'XH', 'YAV', 'YAV_CM',
      'YO', 'YO_NG', 'DJE', 'DJE_NE', 'ZU', 'ZU_ZA'
  )"/>

  <!-- ==================================================================
       FUNCIONES: TEXTO E IDENTIFICADORES
       ================================================================== -->

  <!-- TEXTO PLANO DE CONTENIDO MIXTO -->
  <xsl:function name="gbt:texto" as="xs:string">
    <xsl:param name="nodos" as="node()*"/>
    <xsl:sequence select="normalize-space(string-join($nodos//text(), ''))"/>
  </xsl:function>

  <!-- UN DOI SIN EL RESOLVEDOR DELANTE -->
  <xsl:function name="gbt:doi" as="xs:string">
    <xsl:param name="valor" as="item()?"/>
    <xsl:sequence select="replace(normalize-space(string($valor)), '^https?://(www\.)?(dx\.)?doi\.org/', '', 'i')"/>
  </xsl:function>

  <!-- LA FORMA DE DOI QUE ACEPTA THOTH (Doi::from_str, thoth-api/src/model/mod.rs) -->
  <xsl:function name="gbt:doi-valido" as="xs:boolean">
    <xsl:param name="doi" as="xs:string"/>
    <xsl:sequence select="matches($doi, '^10\.[0-9]{4,9}/[\-._;()/:a-zA-Z0-9&lt;&gt;+\[\]]+$')"/>
  </xsl:function>

  <!-- UN ISBN-13 CON SU DÍGITO DE CONTROL: THOTH SOLO ACEPTA ISBN-13
       (Isbn::from_str PARSEA Isbn13). PESOS 1 Y 3, SUMA MÚLTIPLO DE 10 -->
  <xsl:function name="gbt:isbn-valido" as="xs:boolean">
    <xsl:param name="isbn" as="xs:string"/>
    <xsl:variable name="d" select="replace($isbn, '[\s\-]', '')"/>
    <xsl:sequence select="matches($d, '^97[89][0-9]{10}$')
        and (sum(for $i in 1 to 13
                 return xs:integer(substring($d, $i, 1)) * (if ($i mod 2 = 1) then 1 else 3)) mod 10 = 0)"/>
  </xsl:function>

  <!-- EL ORCID SIN LA DIRECCIÓN -->
  <xsl:function name="gbt:orcid-id" as="xs:string">
    <xsl:param name="valor" as="item()?"/>
    <xsl:sequence select="replace(normalize-space(string($valor)), '^.*orcid\.org/', '', 'i')"/>
  </xsl:function>

  <!-- UN ORCID VÁLIDO: LA FORMA DE THOTH (Orcid::from_str) Y EL DÍGITO DE
       CONTROL ISO 7064 11,2, QUE THOTH NO CONTROLA (DECISIÓN 5) -->
  <xsl:function name="gbt:orcid-valido" as="xs:boolean">
    <xsl:param name="id" as="xs:string"/>
    <xsl:variable name="d" select="replace($id, '-', '')"/>
    <xsl:variable name="total" select="fold-left(1 to 15, 0,
        function($t, $i) { ($t + xs:integer(substring($d, $i, 1))) * 2 })"/>
    <xsl:variable name="resto" select="(12 - ($total mod 11)) mod 11"/>
    <xsl:sequence select="matches($id, '^[0-9]{4}-[0-9]{4}-[0-9]{4}-[0-9]{3}[0-9X]$')
        and substring($d, 16, 1) = (if ($resto = 10) then 'X' else string($resto))"/>
  </xsl:function>

  <!-- EL ROR SIN LA DIRECCIÓN, Y SU FORMA SEGÚN THOTH (Ror::from_str) -->
  <xsl:function name="gbt:ror-id" as="xs:string">
    <xsl:param name="valor" as="item()?"/>
    <xsl:sequence select="replace(normalize-space(string($valor)), '^.*ror\.org/', '', 'i')"/>
  </xsl:function>
  <xsl:function name="gbt:ror-valido" as="xs:boolean">
    <xsl:param name="id" as="xs:string"/>
    <xsl:sequence select="matches($id, '^0[a-hjkmnp-z0-9]{6}[0-9]{2}$')"/>
  </xsl:function>

  <!-- UN NÚMERO DE VOLUMEN: ARÁBIGO O ROMANO (IV → 4); VACÍO SI NO ES NINGUNO -->
  <xsl:function name="gbt:numero" as="xs:integer?">
    <xsl:param name="valor" as="xs:string"/>
    <xsl:variable name="v" select="upper-case(normalize-space($valor))"/>
    <xsl:choose>
      <xsl:when test="matches($v, '^[0-9]+$')">
        <xsl:sequence select="xs:integer($v)"/>
      </xsl:when>
      <xsl:when test="matches($v, '^M{0,3}(CM|CD|D?C{0,3})(XC|XL|L?X{0,3})(IX|IV|V?I{0,3})$') and $v != ''">
        <xsl:variable name="valores" select="for $c in string-to-codepoints($v)
            return map {'I':1,'V':5,'X':10,'L':50,'C':100,'D':500,'M':1000}(codepoints-to-string($c))"/>
        <xsl:sequence select="sum(for $i in 1 to count($valores)
            return if ($i lt count($valores) and $valores[$i] lt $valores[$i + 1])
                   then - $valores[$i] else $valores[$i])"/>
      </xsl:when>
    </xsl:choose>
  </xsl:function>

  <!-- ==================================================================
       FUNCIONES: CORRESPONDENCIAS
       ================================================================== -->

  <!-- EL tipo_capitulo Y EL nombre_archivo DE UNA PIEZA, POR SU id EN EL
       MANIFIESTO -->
  <!-- SI UNA PIEZA VA A THOTH (VER $tipos-fuera Y $tipos-con-identidad) -->
  <xsl:function name="gbt:va" as="xs:boolean">
    <xsl:param name="pieza" as="element()"/>
    <xsl:variable name="tipo" select="gbt:tipo-pieza($pieza)"/>
    <xsl:sequence select="
        if ($tipo = $tipos-fuera) then false()
        else if ($tipo = $tipos-con-identidad)
          then exists(gbt:contribuyentes($pieza/db:info)) or normalize-space($pieza/db:info/db:biblioid[@class = 'doi'][1]) != ''
        else true()"/>
  </xsl:function>

  <xsl:function name="gbt:tipo-pieza" as="xs:string">
    <xsl:param name="pieza" as="element()"/>
    <xsl:sequence select="string(($manif//capitulo[@id_capitulo = substring-after($pieza/@xml:id, 'cap-')]/@tipo_capitulo)[1])"/>
  </xsl:function>
  <xsl:function name="gbt:archivo" as="xs:string">
    <xsl:param name="pieza" as="element()"/>
    <xsl:sequence select="string(($manif//capitulo[@id_capitulo = substring-after($pieza/@xml:id, 'cap-')]/@nombre_archivo)[1])"/>
  </xsl:function>

  <!-- ============================================
       Función   : gbt:toc
       Propósito : EL SUMARIO DEL LIBRO PARA EL CAMPO toc DE THOTH (TEXTO
                   PLANO; SALE AL ONIX COMO TextContent 04). SIGUE AL SUMARIO
                   IMPRESO: LAS PIEZAS EN EL ORDEN DEL LIBRO Y CADA PARTE
                   ANTES DE SU PRIMERA PIEZA, COMO EL PDF (m_GenerarPDFLibro,
                   APARTADO 7.2). UNA LÍNEA POR RENGLÓN; LA PIEZA DE UNA PARTE
                   VA SANGRADA CON DOS ESPACIOS. SIN NÚMEROS: LOS CALCULA
                   LaTeX Y NO ESTÁN EN NINGÚN DATO. EN UN LIBRO COLECTIVO LA
                   PIEZA LLEVA SUS AUTORES DESPUÉS DE « / » (LA MENCIÓN DE
                   RESPONSABILIDAD DE LA ISBD)
       Parámetros: ninguno — LEE $todas Y $manif
       Retorna   : xs:string — EL SUMARIO; VACÍO SI NO HAY PIEZAS CON TÍTULO
       ============================================ -->
  <xsl:variable name="tipos-sin-sumario" select="('portadilla', 'portada', 'creditos', 'colofon', 'dedicatoria')"/>
  <xsl:function name="gbt:toc" as="xs:string">
    <xsl:variable name="colectivo" select="gbt:tipo-obra(normalize-space($info/db:bibliomisc[@role = 'tipo-libro'][1])) = 'EDITED_BOOK'"/>
    <xsl:variable name="lista" select="$todas[not(gbt:tipo-pieza(.) = $tipos-sin-sumario)][gbt:texto(db:info/db:title) != '']"/>
    <xsl:variable name="lineas" as="xs:string*">
      <xsl:for-each select="$lista">
        <xsl:variable name="i" select="position()"/>
        <xsl:variable name="parte" select="gbt:parte(.)"/>
        <!-- LA PARTE ABRE CUANDO CAMBIA RESPECTO DE LA PIEZA ANTERIOR -->
        <xsl:if test="$parte != '' and ($i = 1 or gbt:parte($lista[$i - 1]) != $parte)">
          <xsl:variable name="p" select="$manif/partes/parte[@id_parte = $parte][1]"/>
          <xsl:sequence select="string-join((normalize-space($p/@titulo), normalize-space($p/@subtitulo))[. != ''], ': ')"/>
        </xsl:if>
        <xsl:variable name="titulo" select="string-join((gbt:texto(db:info/db:title), gbt:texto(db:info/db:subtitle))[. != ''], ': ')"/>
        <!-- LOS AUTORES DE LA PIEZA: PERSONAS Y CORPORATIVOS, NO EDITORES NI TRADUCTORES -->
        <xsl:variable name="autores" select="if ($colectivo)
            then string-join(gbt:contribuyentes(db:info)[gbt:rol(.) = 'AUTHOR'] !
                (if (gbt:texto(db:orgname) != '') then gbt:texto(db:orgname)
                 else normalize-space(concat(gbt:texto(db:personname/db:firstname), ' ', gbt:texto(db:personname/db:surname)))), ', ')
            else ''"/>
        <xsl:sequence select="concat(if ($parte != '') then '  ' else '', $titulo, if ($autores != '') then concat(' / ', $autores) else '')"/>
      </xsl:for-each>
    </xsl:variable>
    <xsl:sequence select="string-join($lineas, '&#10;')"/>
  </xsl:function>

  <!-- LA PARTE DE UNA PIEZA (id_parte DEL MANIFIESTO); VACÍO SI NO ESTÁ EN NINGUNA -->
  <xsl:function name="gbt:parte" as="xs:string">
    <xsl:param name="pieza" as="element()"/>
    <xsl:sequence select="string(($manif//capitulo[@id_capitulo = substring-after($pieza/@xml:id, 'cap-')]/@id_parte)[1])"/>
  </xsl:function>

  <xsl:function name="gbt:tipo-obra" as="xs:string">
    <xsl:param name="tipo" as="xs:string"/>
    <xsl:sequence select="
        if ($tipo = ('obra_colectiva', 'compilacion', 'actas')) then 'EDITED_BOOK'
        else if ($tipo = 'manual') then 'TEXTBOOK'
        else 'MONOGRAPH'"/>
  </xsl:function>

  <xsl:function name="gbt:estado" as="xs:string">
    <xsl:param name="estado" as="xs:string"/>
    <xsl:sequence select="
        if ($estado = ('publicado', 'agotado')) then 'ACTIVE'
        else if ($estado = 'descatalogado') then 'WITHDRAWN'
        else 'FORTHCOMING'"/>
  </xsl:function>

  <!-- BCP 47 → LanguageCode (ISO 639-2/B, MAYÚSCULAS); VACÍO SI NO ESTÁ -->
  <xsl:function name="gbt:idioma" as="xs:string">
    <xsl:param name="bcp47" as="xs:string?"/>
    <xsl:variable name="principal" select="lower-case(tokenize(normalize-space($bcp47), '-')[1])"/>
    <xsl:sequence select="if ($principal = '') then '' else upper-case(($gbt:iso639($principal), '')[1])"/>
  </xsl:function>

  <!-- BCP 47 → LocaleCode: LA ETIQUETA ENTERA SI THOTH LA TIENE (es-AR →
       ES_AR), SI NO LA SUBETIQUETA PRINCIPAL; VACÍO SI NINGUNA -->
  <xsl:function name="gbt:locale" as="xs:string">
    <xsl:param name="bcp47" as="xs:string?"/>
    <xsl:variable name="entera" select="upper-case(replace(normalize-space($bcp47), '-', '_'))"/>
    <xsl:variable name="principal" select="tokenize($entera, '_')[1]"/>
    <xsl:sequence select="
        if ($entera != '' and $entera = $gbt:locales) then $entera
        else if ($principal != '' and $principal = $gbt:locales) then $principal
        else ''"/>
  </xsl:function>

  <!-- EL IDIOMA DE UNA PIEZA: idioma-capitulo (ESQUEMA 2.9.0), SI NO EL
       xml:lang QUE LE PUSO EL ENSAMBLADO -->
  <xsl:function name="gbt:idioma-pieza" as="xs:string">
    <xsl:param name="pieza" as="element()"/>
    <xsl:variable name="propio" select="normalize-space($pieza/db:info/db:bibliomisc[@role = 'idioma-capitulo'][1])"/>
    <xsl:sequence select="if ($propio != '') then $propio else string(($pieza/ancestor-or-self::*/@xml:lang)[last()])"/>
  </xsl:function>

  <!-- LAS CONTRIBUCIONES QUE VAN, EN ORDEN: PERSONAS Y AUTORES CORPORATIVOS.
       NO VAN EL DIRECTOR DE COLECCIÓN, EL ANÓNIMO NI EL «et al.» -->
  <xsl:function name="gbt:contribuyentes" as="element()*">
    <xsl:param name="info" as="element()"/>
    <xsl:sequence select="($info/db:author | $info/db:editor | $info/db:othercredit | $info/db:authorgroup/db:collab)
        [not(@otherclass = ('director-coleccion', 'etal'))]
        [not(db:personname/db:othername[@role = 'anonymous'])]"/>
  </xsl:function>

  <xsl:function name="gbt:rol" as="xs:string">
    <xsl:param name="c" as="element()"/>
    <xsl:sequence select="
        if (local-name($c) = 'editor') then (if ($c/@role = 'collaborator') then 'CONTRIBUTIONS_BY' else 'EDITOR')
        else if ($c/@class = 'translator') then 'TRANSLATOR'
        else if ($c/@class = 'graphicdesigner') then 'ILLUSTRATOR'
        else if ($c/@otherclass = 'prologuista-externo') then 'FOREWORD_BY'
        else 'AUTHOR'"/>
  </xsl:function>

  <!-- ==================================================================
       FUNCIONES: LA REPRESENTACIÓN XML DE JSON (XPath 3.1, §17.5)
       ================================================================== -->

  <!-- UNA CADENA, O null SI ESTÁ VACÍA -->
  <!-- LA COLECCIÓN A LA QUE PERTENECE LA DIRECCIÓN: LA PRIMERA CON
       relation="series" (NO UNA SUBSERIE); SI NO HAY, LA PRIMERA QUE HAYA -->
  <xsl:function name="gbt:coleccion-principal" as="element()?">
    <xsl:param name="info" as="element()"/>
    <xsl:sequence select="($info/db:biblioset[@relation = 'series'], $info/db:biblioset[@relation = 'subseries'])[1]"/>
  </xsl:function>

  <!-- LA DESCRIPCIÓN DE LA COLECCIÓN EN THOTH: QUIÉN LA DIRIGE (TOBY,
       16/12/2026: «SERIES EDITORS» VAN EN LA DESCRIPCIÓN DE LA SERIE).
       '' SI EL LIBRO NO TIENE DIRECCIÓN DE COLECCIÓN -->
  <xsl:function name="gbt:direccion-coleccion" as="xs:string">
    <xsl:param name="info" as="element()"/>
    <!-- NOMBRE Y APELLIDO UNIDOS CON ESPACIO: NO DEPENDE DE LA SANGRÍA DEL CANÓNICO -->
    <xsl:variable name="nombres" select="$info/db:othercredit[@otherclass = 'director-coleccion']/db:personname
        ! string-join((db:firstname, db:surname) ! gbt:texto(.), ' ')"/>
    <xsl:sequence select="if (empty($nombres)) then '' else concat('Dirección de la colección: ', string-join($nombres, ', '), '.')"/>
  </xsl:function>

  <xsl:function name="gbt:s" as="element()">
    <xsl:param name="clave" as="xs:string"/>
    <xsl:param name="valor" as="xs:string?"/>
    <xsl:choose>
      <xsl:when test="normalize-space($valor) != ''">
        <fn:string key="{$clave}"><xsl:value-of select="$valor"/></fn:string>
      </xsl:when>
      <xsl:otherwise><fn:null key="{$clave}"/></xsl:otherwise>
    </xsl:choose>
  </xsl:function>

  <!-- UN ENTERO, O null SI NO LO ES -->
  <!-- ============================================
       Función   : gbt:cuentas
       Propósito : LAS CLAVES imageCount Y tableCount DE UNA OBRA, CONTADAS
                   EN EL CANÓNICO: FIGURAS (CON O SIN TÍTULO, GRÁFICOS
                   INCLUIDOS, SC-69) Y CUADROS (CON O SIN TÍTULO). LA TAPA
                   VIVE EN db:info Y NO ES FIGURA: NO CUENTA. AUDIO Y VIDEO
                   NO SE ENVÍAN: GBPUBLISHER NO LOS MANEJA
       Parámetros: obra As element() — EL LIBRO O LA PIEZA
       Retorna   : element()* — LOS DOS fn:number
       ============================================ -->
  <xsl:function name="gbt:cuentas" as="element()*">
    <xsl:param name="obra" as="element()"/>
    <xsl:sequence select="gbt:n('imageCount', count($obra//(db:figure | db:informalfigure)))"/>
    <xsl:sequence select="gbt:n('tableCount', count($obra//(db:table | db:informaltable)))"/>
  </xsl:function>

  <!-- ==================================================================
       REFERENCIAS (15/12/2026)
       ================================================================== -->
  <!-- LA MARCA DE LA BIBLIOGRAFÍA DE UNA PIEZA EN citas.html: LA SUYA SI
       TRAE <bibliography> (gbct:marca-bib, COMO EL EPUB); '' SI NO, PORQUE
       SUS CITAS VAN A LA CONSOLIDADA, QUE ES DEL LIBRO -->
  <xsl:function name="gbt:marca-pieza" as="xs:string">
    <xsl:param name="pieza" as="element()"/>
    <xsl:sequence select="if (exists($pieza//db:bibliography)) then gbct:marca-bib($pieza) else ''"/>
  </xsl:function>

  <!-- LAS ENTRADAS DE citas.html DE UNA MARCA; VACÍO SIN PASADA O SIN MARCA
       ('' ES NINGUNA) -->
  <xsl:function name="gbt:entradas" as="element()*">
    <xsl:param name="marca" as="xs:string"/>
    <xsl:sequence select="if (not($gbct:tex4ht) or $marca = '') then ()
        else gbct:entradas-bib($marca, false(), gbct:estilo-numerico($estilo_cita))"/>
  </xsl:function>

  <!-- LAS CLAVES CITADAS EN UN ÁMBITO (LA PIEZA, O EL LIBRO ENTERO CON LA
       CONSOLIDADA), SIN EL PREFIJO cap-N-bib- (gbct:clave) -->
  <xsl:function name="gbt:claves-citadas" as="xs:string*">
    <xsl:param name="ambito" as="element()"/>
    <xsl:sequence select="distinct-values($ambito//db:biblioref ! gbct:clave(@linkend))"/>
  </xsl:function>

  <!-- EL DOI DE UNA ENTRADA DE BIBLIOGRAFÍA DEL CANÓNICO, SIN https://doi.org/;
       '' SI NO TIENE -->
  <xsl:function name="gbt:doi-entrada" as="xs:string">
    <xsl:param name="entrada" as="element()?"/>
    <xsl:sequence select="gbt:doi($entrada/db:biblioid[@class = 'doi'][1])"/>
  </xsl:function>

  <!-- EL TEXTO PLANO DE UNA ENTRADA DE citas.html. LO QUE EN PANTALLA RESUELVE
       EL MARCADO SE ESCRIBE CON CARACTERES: EL VOLADO DE n.<sup>o</sup> ES
       «º» (Y «ª»), Y UNA SIGLA ESCRITA EN MINÚSCULAS PARA VERSALITAS
       (versalitas-todas: «issn», «doi») VA EN MAYÚSCULAS. LOS NOMBRES EN
       VERSALITAS (VERONA, SC-56) QUEDAN COMO ESTÁN ESCRITOS -->
  <xsl:function name="gbt:texto-cita" as="xs:string">
    <xsl:param name="entrada" as="element()"/>
    <xsl:sequence select="normalize-space(string-join(
        for $t in $entrada//text()
        return if ($t/parent::*[local-name() = 'sup'] and string($t) = 'o') then 'º'
          else if ($t/parent::*[local-name() = 'sup'] and string($t) = 'a') then 'ª'
          else if ($t/ancestor::*[tokenize(@class, '\s+') = 'versalitas-todas'] and string($t) = lower-case($t)) then upper-case($t)
          else string($t), ''))"/>
  </xsl:function>

  <!-- LOS CAMPOS DE UNA REFERENCIA CON LAS REGLAS DE THOTH (CHECK DE SU
       TABLA reference, v1.19.0). UN CAMPO QUE NO CUMPLE HARÍA RECHAZAR LA
       REFERENCIA ENTERA: NO VA, Y «verificar» LO AVISA (gbt:descartes-ref).
       CLAVES: LAS DE json::thoth; edition ES UN ENTERO > 0, EL ISBN UN
       ISBN-13 VÁLIDO SIN GUIONES (THOTH LOS PONE), EL ISSN CON GUION,
       LAS FECHAS COMPLETAS: SOLO EL AÑO → AAAA-01-01, COMO PIDE LA
       DESCRIPCIÓN DE publicationDate («Day and month should be set to 01
       when only the publication year is known») -->
  <xsl:function name="gbt:campos-ref" as="map(xs:string, xs:string)">
    <xsl:param name="e" as="element()?"/>
    <xsl:variable name="c" select="if (exists($e)) then gbre:campos($e) else map {}"/>
    <xsl:variable name="issn" select="upper-case(replace(($c?issn, '')[1], '\s', ''))"/>
    <xsl:variable name="isbn" select="replace(($c?isbn, '')[1], '[\s\-]', '')"/>
    <xsl:variable name="edicion" select="($c?edicion, '')[1]"/>
    <!-- LA FECHA COMPLETA SI EXISTE (2019-02-30 NO); SI NO, EL AÑO SOLO -->
    <xsl:variable name="completa" select="substring(concat(($c?fecha, '')[1], '-01-01'), 1, 10)"/>
    <xsl:variable name="fecha" select="if (map:contains($c, 'fecha') and $completa castable as xs:date) then $completa
        else if (map:contains($c, 'anio')) then concat($c?anio, '-01-01') else ''"/>
    <xsl:variable name="url" select="($c?url, '')[1]"/>
    <xsl:variable name="consulta" select="($c?fecha-consulta, '')[1]"/>
    <xsl:variable name="pares" as="map(xs:string, xs:string)*">
      <!-- LOS TEXTOS PASAN COMO ESTÁN: THOTH SOLO PIDE QUE NO ESTÉN VACÍOS -->
      <xsl:variable name="textos" select="map {'autor': 'author', 'revista': 'journalTitle',
          'titulo-articulo': 'articleTitle', 'titulo-volumen': 'volumeTitle', 'serie': 'seriesTitle',
          'volumen': 'volume', 'numero': 'issue', 'primera-pagina': 'firstPage'}"/>
      <xsl:for-each select="map:keys($textos)[map:contains($c, .)]">
        <xsl:sequence select="map {$textos(.): $c(.)}"/>
      </xsl:for-each>
      <!-- reference_issn_check: \d{4}\-\d{3}(\d|X) -->
      <xsl:if test="matches($issn, '^[0-9]{4}-?[0-9]{3}[0-9X]$')">
        <xsl:sequence select="map {'issn': concat(substring($issn, 1, 4), '-', substring(replace($issn, '-', ''), 5))}"/>
      </xsl:if>
      <!-- reference_isbn_check E Isbn::from_str: SOLO ISBN-13 -->
      <xsl:if test="$isbn != '' and gbt:isbn-valido($isbn)">
        <xsl:sequence select="map {'isbn': $isbn}"/>
      </xsl:if>
      <!-- edition ES i32 Y reference_edition_check PIDE > 0 -->
      <xsl:if test="$edicion castable as xs:integer">
        <xsl:if test="xs:integer($edicion) gt 0 and xs:integer($edicion) le 2147483647">
          <xsl:sequence select="map {'edition': string(xs:integer($edicion))}"/>
        </xsl:if>
      </xsl:if>
      <xsl:if test="$fecha castable as xs:date">
        <xsl:sequence select="map {'publicationDate': $fecha}"/>
      </xsl:if>
      <!-- reference_url_check: ESQUEMA://ANFITRIÓN.CON.PUNTO -->
      <xsl:if test="matches($url, '^[^:]*://([^/:]*:[^/@]*@)?([^/:.]*\.)+[^:/]+', 'i')">
        <xsl:sequence select="map {'url': $url}"/>
      </xsl:if>
      <xsl:if test="$consulta castable as xs:date">
        <xsl:sequence select="map {'retrievalDate': $consulta}"/>
      </xsl:if>
    </xsl:variable>
    <xsl:sequence select="map:merge($pares)"/>
  </xsl:function>

  <!-- LO QUE LA ENTRADA TRAE Y THOTH NO ACEPTARÍA: UNA FRASE POR CAMPO,
       PARA LOS AVISOS DE «verificar» -->
  <xsl:function name="gbt:descartes-ref" as="xs:string*">
    <xsl:param name="e" as="element()"/>
    <xsl:variable name="c" select="gbre:campos($e)"/>
    <xsl:variable name="t" select="gbt:campos-ref($e)"/>
    <xsl:if test="map:contains($c, 'issn') and not(map:contains($t, 'issn'))">
      <xsl:sequence select="concat('el ISSN «', $c?issn, '» no tiene la forma NNNN-NNNN')"/>
    </xsl:if>
    <xsl:if test="map:contains($c, 'isbn') and not(map:contains($t, 'isbn'))">
      <xsl:sequence select="concat('el ISBN «', $c?isbn, '» no es un ISBN-13 válido (Thoth no admite ISBN-10)')"/>
    </xsl:if>
    <xsl:if test="map:contains($c, 'edicion') and not(map:contains($t, 'edition'))">
      <xsl:sequence select="concat('la edición «', $c?edicion, '» no es un número entero')"/>
    </xsl:if>
    <xsl:if test="map:contains($c, 'url') and not(map:contains($t, 'url'))">
      <xsl:sequence select="concat('la URL «', $c?url, '» no es una dirección completa (esquema://anfitrión)')"/>
    </xsl:if>
    <xsl:if test="map:contains($c, 'fecha-consulta') and not(map:contains($t, 'retrievalDate'))">
      <xsl:sequence select="concat('la fecha de consulta «', $c?fecha-consulta, '» no es una fecha completa AAAA-MM-DD')"/>
    </xsl:if>
  </xsl:function>

  <!-- LAS REFERENCIAS DE UNA OBRA: UNA POR ENTRADA DE citas.html, EN EL
       ORDEN DE biblatex. unstructuredCitation ES EL TEXTO DE LA ENTRADA SIN
       SU ETIQUETA [n]; EL DOI, EL DE SU biblioentry SI THOTH LO ACEPTA (UNO
       MAL FORMADO HARÍA FALLAR EL ALTA: VA SIN DOI, CON AVISO EN
       «verificar»). LOS DEMÁS CAMPOS SALEN DEL biblioentry (gbt:campos-ref);
       componentNumber Y LOS DE NORMAS (standard*) VAN null: EL .bib NO LOS
       DISTINGUE. EL ORDEN DE LAS CLAVES ES EL DE json::thoth -->
  <xsl:function name="gbt:referencias" as="element(fn:map)*">
    <xsl:param name="marca" as="xs:string"/>
    <xsl:param name="fuente" as="element()"/>
    <xsl:for-each select="gbt:entradas($marca)">
      <xsl:variable name="clave" select="gbct:clave-entrada(.)"/>
      <xsl:variable name="e" select="($fuente//db:biblioentry)[gbct:clave(@xml:id) = $clave][1]"/>
      <xsl:variable name="doi" select="gbt:doi-entrada($e)"/>
      <xsl:variable name="r" select="gbt:campos-ref($e)"/>
      <fn:map>
        <fn:number key="referenceOrdinal"><xsl:value-of select="position()"/></fn:number>
        <xsl:sequence select="gbt:s('doi', if ($doi != '' and gbt:doi-valido($doi)) then concat('https://doi.org/', $doi) else '')"/>
        <xsl:sequence select="gbt:s('unstructuredCitation', gbt:texto-cita(.))"/>
        <xsl:for-each select="('issn', 'isbn', 'journalTitle', 'articleTitle', 'seriesTitle', 'volumeTitle')">
          <xsl:sequence select="gbt:s(., $r(.))"/>
        </xsl:for-each>
        <xsl:sequence select="gbt:n('edition', $r?edition)"/>
        <xsl:for-each select="('author', 'volume', 'issue', 'firstPage')">
          <xsl:sequence select="gbt:s(., $r(.))"/>
        </xsl:for-each>
        <xsl:for-each select="('componentNumber', 'standardDesignator', 'standardsBodyName', 'standardsBodyAcronym')">
          <fn:null key="{.}"/>
        </xsl:for-each>
        <xsl:for-each select="('url', 'publicationDate', 'retrievalDate')">
          <xsl:sequence select="gbt:s(., $r(.))"/>
        </xsl:for-each>
      </fn:map>
    </xsl:for-each>
  </xsl:function>

  <xsl:function name="gbt:verificar-referencias" as="xs:string*">
    <xsl:param name="marca" as="xs:string"/>
    <xsl:param name="ambito" as="element()"/>
    <xsl:param name="donde" as="xs:string"/>
    <xsl:variable name="citadas" select="gbt:claves-citadas($ambito)"/>
    <xsl:variable name="impresas" select="gbt:entradas($marca) ! gbct:clave-entrada(.)"/>
    <xsl:variable name="faltan" select="$citadas[not(. = $impresas)]"/>
    <xsl:variable name="sobran" select="$impresas[not(. = $citadas)]"/>
    <xsl:choose>
      <xsl:when test="empty($citadas)"/>
      <xsl:when test="not($gbct:tex4ht)">
        <xsl:sequence select="concat('freno&#9;', $donde, ': tiene referencias y no hay bibliografía de pantalla: genere antes el EPUB o el HTML del libro')"/>
      </xsl:when>
      <xsl:when test="exists($faltan) or exists($sobran)">
        <xsl:sequence select="concat('freno&#9;', $donde, ': la bibliografía de pantalla no coincide con las citas',
            if (exists($faltan)) then concat('; faltan ', string-join($faltan, ', ')) else '',
            if (exists($sobran)) then concat('; sobran ', string-join($sobran, ', ')) else '',
            ': genere de nuevo el EPUB o el HTML del libro')"/>
      </xsl:when>
    </xsl:choose>
    <xsl:for-each select="$ambito//db:biblioentry[gbct:clave(@xml:id) = $citadas]">
      <xsl:variable name="doi" select="gbt:doi-entrada(.)"/>
      <xsl:if test="$doi != '' and not(gbt:doi-valido($doi))">
        <xsl:sequence select="concat('aviso&#9;', $donde, ': el DOI de la referencia ', gbct:clave(@xml:id), ' (', $doi, ') no tiene la forma 10.NNNN/…: va solo con el texto')"/>
      </xsl:if>
      <!-- UN CAMPO QUE THOTH RECHAZARÍA NO VA (LA REFERENCIA SÍ, CON EL RESTO) -->
      <xsl:variable name="clave" select="gbct:clave(@xml:id)"/>
      <xsl:for-each select="gbt:descartes-ref(.)">
        <xsl:sequence select="concat('aviso&#9;', $donde, ': en la referencia ', $clave, ' ', ., ': va sin ese dato')"/>
      </xsl:for-each>
    </xsl:for-each>
  </xsl:function>

  <xsl:function name="gbt:n" as="element()">
    <xsl:param name="clave" as="xs:string"/>
    <xsl:param name="valor" as="xs:anyAtomicType?"/>
    <xsl:choose>
      <xsl:when test="normalize-space(string($valor)) castable as xs:integer">
        <fn:number key="{$clave}"><xsl:value-of select="xs:integer(normalize-space(string($valor)))"/></fn:number>
      </xsl:when>
      <xsl:otherwise><fn:null key="{$clave}"/></xsl:otherwise>
    </xsl:choose>
  </xsl:function>

  <xsl:function name="gbt:b" as="element()">
    <xsl:param name="clave" as="xs:string"/>
    <xsl:param name="valor" as="xs:boolean"/>
    <fn:boolean key="{$clave}"><xsl:value-of select="$valor"/></fn:boolean>
  </xsl:function>

  <!-- ==================================================================
       VERIFICAR (generar_thoth_libro.sh, -it:verificar): UN RENGLÓN POR
       PROBLEMA, SEPARADO POR TABULADOR
         freno  mensaje      NO SE GENERA EL JSON
         aviso  mensaje      SE GENERA Y SE INFORMA
       Y AL FINAL UNO DE RESUMEN:
         libro  título  piezas  contribuciones
       ================================================================== -->
  <xsl:template name="verificar">
    <xsl:result-document format="texto">
      <xsl:variable name="lineas" as="xs:string*">
        <!-- EL LIBRO -->
        <xsl:if test="gbt:texto($info/db:title) = ''">
          <xsl:sequence select="'freno&#9;el libro no tiene título'"/>
        </xsl:if>
        <!-- EL SUMARIO (toc): UNA PIEZA EN UNA PARTE QUE EL MANIFIESTO NO
             DECLARA ES UN MANIFIESTO INCOHERENTE; SE FRENA EN LUGAR DE DAR UN
             SUMARIO SIN ESA PARTE -->
        <xsl:for-each select="distinct-values($manif/capitulos/capitulo/@id_parte[not(. = $manif/partes/parte/@id_parte)])">
          <xsl:sequence select="concat('freno&#9;una pieza está en la parte ', ., ', que el manifiesto del libro no declara: vuelva a generar el JSON')"/>
        </xsl:for-each>
        <xsl:for-each select="$manif/partes/parte[@id_parte = $manif/capitulos/capitulo/@id_parte][normalize-space(@titulo) = '']">
          <xsl:sequence select="concat('freno&#9;la parte ', @orden, ' del libro no tiene título: el sumario (toc) la necesita')"/>
        </xsl:for-each>
        <xsl:if test="gbt:locale($book/@xml:lang) = ''">
          <xsl:sequence select="concat('freno&#9;el idioma principal del libro («', $book/@xml:lang, '») no tiene código en Thoth')"/>
        </xsl:if>
        <xsl:if test="$doi-libro != '' and not(gbt:doi-valido($doi-libro))">
          <xsl:sequence select="concat('freno&#9;el DOI del libro, ', $doi-libro, ', no tiene la forma 10.NNNN/…')"/>
        </xsl:if>
        <xsl:for-each select="$info/db:biblioid[@class = 'isbn'][normalize-space() != '']">
          <xsl:if test="not(gbt:isbn-valido(.))">
            <xsl:sequence select="concat('freno&#9;el ISBN ', normalize-space(.), ' (', @role, ') no es un ISBN-13 válido: falla el dígito de control o la forma')"/>
          </xsl:if>
        </xsl:for-each>
        <xsl:variable name="isbn-p" select="normalize-space($info/db:biblioid[@class = 'isbn'][@role = 'print'][1])"/>
        <xsl:variable name="isbn-epub" select="normalize-space($info/db:biblioid[@class = 'isbn'][@role = 'epub'][1])"/>
        <xsl:variable name="isbn-pdf" select="normalize-space($info/db:biblioid[@class = 'isbn'][@role = 'pdf'][1])"/>
        <xsl:variable name="encuadernacion" select="normalize-space($info/db:bibliomisc[@role = 'encuadernacion'][1])"/>
        <!-- UN ISBN POR FORMATO: EL DEL EPUB NO PUEDE SER EL DEL IMPRESO Y EL PDF -->
        <xsl:if test="$isbn-p != '' and $isbn-p = $isbn-epub">
          <xsl:sequence select="concat('freno&#9;el ISBN del impreso y PDF y el del EPUB son el mismo (', $isbn-p, '): un ISBN por formato')"/>
        </xsl:if>
        <!-- EL PROPIO DEL PDF (2.14.0) TAMPOCO PUEDE REPETIR OTRO: VACÍO, EL PDF COMPARTE EL DEL IMPRESO -->
        <xsl:if test="$isbn-pdf != '' and $isbn-pdf = ($isbn-p, $isbn-epub)">
          <xsl:sequence select="concat('freno&#9;el ISBN propio del PDF (', $isbn-pdf, ') repite el de otro formato: si el PDF comparte el del impreso, deje vacío isbn-pdf')"/>
        </xsl:if>
        <!-- EL AVISO SOLO SI DE VERDAD LO COMPARTEN: HAY PDF Y NO TIENE EL SUYO.
             THOTH (TOBY, 16/12/2026): CADA PUBLICACIÓN ES UN PRODUCTO ONIX, Y
             DOS CON EL MISMO ISBN PUEDEN MARCARSE COMO DUPLICADOS -->
        <xsl:if test="$isbn-p != '' and $isbn-pdf = '' and normalize-space($info/db:bibliomisc[@role = 'url-descarga-pdf'][1]) != ''">
          <xsl:sequence select="'aviso&#9;el impreso y el PDF comparten el ISBN (la regla de la Cámara del Libro): Thoth lo acepta, pero cada publicación es un producto ONIX y quien lo recibe puede marcar los dos como duplicados; puede cargar isbn-pdf en la ficha del libro'"/>
        </xsl:if>
        <xsl:if test="$isbn-p != '' and $encuadernacion = ''">
          <xsl:sequence select="'aviso&#9;el impreso no tiene encuadernación cargada: va como PAPERBACK (rústica)'"/>
        </xsl:if>
        <xsl:if test="$fecha != '' and not($fecha castable as xs:date)">
          <xsl:sequence select="concat('freno&#9;la fecha de publicación («', $fecha, '») no es una fecha AAAA-MM-DD')"/>
        </xsl:if>
        <xsl:if test="$estado = ('ACTIVE', 'WITHDRAWN') and $fecha = ''">
          <xsl:sequence select="'freno&#9;el libro figura publicado y no tiene fecha completa de publicación: Thoth no acepta una obra publicada sin fecha'"/>
        </xsl:if>
        <xsl:if test="$estado = 'WITHDRAWN'">
          <xsl:sequence select="'aviso&#9;el libro está descatalogado: Thoth pide la fecha de retiro, que gbpublisher no guarda; cárguela en Thoth'"/>
        </xsl:if>
        <xsl:variable name="corto" select="gbt:texto($info/db:bibliomisc[@role = 'descripcion'][1])"/>
        <xsl:if test="string-length($corto) gt 350">
          <xsl:sequence select="concat('freno&#9;la descripción del libro (resumen corto en Thoth) tiene ', string-length($corto), ' caracteres y Thoth admite 350')"/>
        </xsl:if>
        <xsl:if test="$url-libro = ''">
          <xsl:sequence select="'aviso&#9;el libro no tiene url-libro: sin página de la obra, sin dirección de la tapa ni de los capítulos'"/>
        </xsl:if>
        <xsl:for-each select="tokenize(normalize-space($info/db:bibliomisc[@role = 'idiomas-publicacion'][1]), '\s*,\s*')[. != '']">
          <xsl:if test="gbt:idioma(.) = ''">
            <xsl:sequence select="concat('aviso&#9;el idioma de publicación «', ., '» no tiene código ISO 639-2: no va')"/>
          </xsl:if>
        </xsl:for-each>
        <xsl:if test="count($info/db:publisher) gt 1">
          <!-- TOBY, 16/12/2026: LAS DEMÁS EDITORIALES VAN EN LA NOTA GENERAL Y EN
               EL TITULAR DEL COPYRIGHT, QUE SE CARGAN EN LA WEB (enviar_thoth.py
               LOS CONSERVA EN EL REENVÍO: DE_LA_WEB Y DE_LA_WEB_LIBRO) -->
          <xsl:sequence select="concat('aviso&#9;coedición: en Thoth la obra tiene un solo sello; va «', gbt:texto($info/db:publisher[1]/db:publishername),
              '». Cargue «', string-join(subsequence($info/db:publisher, 2) ! gbt:texto(db:publishername), '», «'),
              '» en la web de Thoth, en la nota general y en el titular del copyright: el reenvío los conserva')"/>
        </xsl:if>
        <xsl:for-each select="$info/db:biblioset[normalize-space(db:biblioid[@class = 'issn']) != '']">
          <xsl:sequence select="concat('aviso&#9;el ISSN de «', gbt:texto(db:title), '» va como impreso: gbpublisher guarda uno solo')"/>
        </xsl:for-each>
        <xsl:for-each select="$info/db:biblioset[normalize-space(db:volumenum) != ''][empty(gbt:numero(db:volumenum))]">
          <xsl:sequence select="concat('aviso&#9;el número en «', gbt:texto(db:title), '» («', normalize-space(db:volumenum), '») no es un número: Thoth lo pide entero; no va')"/>
        </xsl:for-each>
        <!-- MATERIAS (ESQUEMA 2.10.0, libro_materia): SIN THEMA LO PIERDEN LOS AGREGADORES
             Y LAS BIBLIOTECAS QUE CLASIFICAN POR THEMA; SIN BISAC, LAS SALIDAS DE THOTH
             PARA JSTOR, PROJECT MUSE Y GOOGLE BOOKS (QUE LO EXIGEN O PIDEN BIC/LCC) -->
        <xsl:variable name="thema" select="$info/db:subjectset[@scheme = 'thema']//db:subjectterm[normalize-space() != '']"/>
        <xsl:variable name="bisac" select="$info/db:subjectset[@scheme = 'bisac']//db:subjectterm[normalize-space() != '']"/>
        <xsl:if test="empty($thema) and empty($bisac)">
          <xsl:sequence select="'aviso&#9;sin códigos Thema ni BISAC: cárguelos en la ficha del libro (Materias)'"/>
        </xsl:if>
        <xsl:if test="exists($bisac) and empty($thema)">
          <xsl:sequence select="'aviso&#9;sin código Thema: OAPEN y DOAB lo usan, y Thoth lo prefiere si hay uno solo'"/>
        </xsl:if>
        <xsl:if test="exists($thema) and empty($bisac)">
          <xsl:sequence select="'aviso&#9;sin código BISAC: las salidas de Thoth para JSTOR, Project MUSE y Google Books lo piden'"/>
        </xsl:if>
        <xsl:for-each select="$bisac[not(matches(normalize-space(.), '^[A-Z]{3}[0-9]{6}$'))]">
          <xsl:sequence select="concat('freno&#9;el código BISAC «', normalize-space(.), '» no tiene la forma de tres letras y seis dígitos')"/>
        </xsl:for-each>
        <xsl:sequence select="gbt:verificar-personas($info, 'el libro')"/>
        <xsl:sequence select="gbt:verificar-financiamiento($info, 'el libro')"/>
        <!-- REFERENCIAS DE LA CONSOLIDADA: LAS CITAS DE TODAS LAS PIEZAS QUE NO
             TIENEN BIBLIOGRAFÍA PROPIA -->
        <xsl:if test="exists($book//db:bibliography[empty(ancestor::*[matches(@xml:id, '^cap-[0-9]+$')])])">
          <xsl:sequence select="gbt:verificar-referencias('libro', $book, 'el libro')"/>
        </xsl:if>
        <!-- UNA PIEZA QUE NO VA, CON BIBLIOGRAFÍA PROPIA: SUS REFERENCIAS NO LLEGAN -->
        <xsl:for-each select="$todas[not(gbt:va(.))][gbt:marca-pieza(.) != ''][exists(.//db:biblioref)]">
          <xsl:sequence select="concat('aviso&#9;', gbt:archivo(.), ': no va a Thoth y sus referencias tampoco')"/>
        </xsl:for-each>
        <!-- LAS QUE NO VAN, PARA QUE SE VEA POR QUÉ FALTAN (NO LAS ESTRUCTURALES) -->
        <xsl:for-each select="$todas[not(gbt:va(.))][not(gbt:tipo-pieza(.) = ('portadilla', 'portada', 'creditos', 'colofon'))]">
          <xsl:sequence select="concat('aviso&#9;', gbt:archivo(.), ': no va a Thoth (', gbt:tipo-pieza(.),
              if (gbt:tipo-pieza(.) = $tipos-con-identidad) then ' sin autoría ni DOI propios' else '', ')')"/>
        </xsl:for-each>

        <!-- LAS PIEZAS -->
        <xsl:for-each select="$piezas">
          <xsl:variable name="archivo" select="gbt:archivo(.)"/>
          <xsl:variable name="doi" select="gbt:doi(db:info/db:biblioid[@class = 'doi'][1])"/>
          <xsl:if test="$doi != '' and not(gbt:doi-valido($doi))">
            <xsl:sequence select="concat('freno&#9;', $archivo, ': el DOI ', $doi, ' no tiene la forma 10.NNNN/…')"/>
          </xsl:if>
          <xsl:if test="$doi != '' and $doi-libro != ''
                        and substring-before($doi, '/') != substring-before($doi-libro, '/')">
            <xsl:sequence select="concat('freno&#9;', $archivo, ': el DOI ', $doi, ' no es del prefijo del libro (', substring-before($doi-libro, '/'), ')')"/>
          </xsl:if>
          <xsl:if test="normalize-space(db:info/db:bibliomisc[@role = 'paginas'][1]) = ''">
            <xsl:sequence select="concat('aviso&#9;', $archivo, ': sin páginas; componé el PDF del libro y volvé a generar')"/>
          </xsl:if>
          <xsl:if test="gbt:locale(gbt:idioma-pieza(.)) = ''">
            <xsl:sequence select="concat('aviso&#9;', $archivo, ': su idioma («', gbt:idioma-pieza(.), '») no tiene código en Thoth; va el del libro')"/>
          </xsl:if>
          <xsl:sequence select="gbt:verificar-personas(db:info, $archivo)"/>
          <xsl:sequence select="gbt:verificar-financiamiento(db:info, $archivo)"/>
          <xsl:if test="gbt:marca-pieza(.) != ''">
            <xsl:sequence select="gbt:verificar-referencias(gbt:marca-pieza(.), ., $archivo)"/>
          </xsl:if>
        </xsl:for-each>
      </xsl:variable>

      <xsl:for-each select="distinct-values($lineas)">
        <xsl:value-of select="."/>
        <xsl:text>&#10;</xsl:text>
      </xsl:for-each>
      <xsl:value-of select="string-join(('libro', gbt:texto($info/db:title), string(count($piezas)),
          string(count(gbt:contribuyentes($info)) + sum(for $p in $piezas return count(gbt:contribuyentes($p/db:info))))), '&#9;')"/>
      <xsl:text>&#10;</xsl:text>
    </xsl:result-document>
  </xsl:template>

  <!-- ==================================================================
       COMPROBAR (generar_thoth_libro.sh, -it:comprobar): RELEE EL JSON
       ESCRITO CON json-doc() Y LO CONTRASTA CON EL CANÓNICO. UN RENGLÓN
       «error<TAB>mensaje» POR DIFERENCIA; NINGUNO SI ESTÁ BIEN. SI EL JSON
       NO SE PUEDE LEER, json-doc() FALLA Y SAXON TERMINA CON ERROR
       ================================================================== -->
  <xsl:param name="json" as="xs:string" select="''"/>
  <xsl:template name="comprobar">
    <xsl:result-document format="texto">
      <xsl:variable name="obra" select="json-doc($json)"/>
      <xsl:variable name="hijos" select="array:flatten($obra?relations)"/>
      <xsl:variable name="errores" as="xs:string*">
        <xsl:if test="not($obra?workType = ('MONOGRAPH', 'EDITED_BOOK', 'TEXTBOOK'))">
          <xsl:sequence select="'error&#9;la obra no tiene un workType de libro'"/>
        </xsl:if>
        <xsl:if test="count(array:flatten($obra?titles)[?canonical]) != 1">
          <xsl:sequence select="'error&#9;la obra no tiene exactamente un título canónico'"/>
        </xsl:if>
        <xsl:if test="count($hijos) != count($piezas)">
          <xsl:sequence select="concat('error&#9;el JSON tiene ', count($hijos), ' capítulo(s) y el canónico ', count($piezas), ' pieza(s) que van')"/>
        </xsl:if>
        <xsl:for-each select="$hijos">
          <xsl:if test="not(?relatedWork?workType = 'BOOK_CHAPTER') or count(array:flatten(?relatedWork?titles)[?canonical]) != 1">
            <xsl:sequence select="concat('error&#9;el capítulo ', ?relationOrdinal, ' no es BOOK_CHAPTER o no tiene un título canónico')"/>
          </xsl:if>
        </xsl:for-each>
      </xsl:variable>
      <xsl:for-each select="$errores">
        <xsl:value-of select="."/>
        <xsl:text>&#10;</xsl:text>
      </xsl:for-each>
    </xsl:result-document>
  </xsl:template>

  <!-- ==================================================================
       VALIDAR (validar_sabor.sh thoth, -it:validar): EL PERFIL THOTH DE LA
       SOLAPA «VALIDACIONES». LEE SOLO EL JSON (json-doc), SIN EL CANÓNICO,
       Y LO MIRA CON LAS REGLAS DE THOTH (thoth-api v1.19.0): LAS FORMAS DE
       DOI, ISBN, ORCID Y ROR, EL RESUMEN CORTO, LA FECHA DE UNA OBRA
       PUBLICADA, UN TÍTULO CANÓNICO POR OBRA, EL CAPÍTULO SIN ISBN. LAS
       FUNCIONES SON LAS MISMAS DE «verificar»: UNA SOLA REGLA (SC-75).
       UN RENGLÓN POR REGISTRO, SEIS CAMPOS SEPARADOS POR TABULADOR:
         grupo  comprobacion  estado  encontrado  esperado  detalle
       ================================================================== -->
  <xsl:template name="validar">
    <xsl:result-document format="texto">
      <xsl:variable name="obra" select="json-doc($json)"/>
      <xsl:variable name="registros" as="xs:string*">
        <xsl:sequence select="gbt:validar-obra($obra, 'libro', ())"/>
        <xsl:for-each select="array:flatten($obra?relations)">
          <xsl:variable name="hijo" select="?relatedWork"/>
          <xsl:variable name="titulo" select="(array:flatten($hijo?titles)[?canonical]?title, '(sin título)')[1]"/>
          <xsl:sequence select="gbt:validar-obra($hijo,
              concat(format-number(?relationOrdinal, '00'), ' ', substring($titulo, 1, 40)),
              gbt:doi(string($obra?doi)))"/>
        </xsl:for-each>
      </xsl:variable>
      <xsl:for-each select="$registros">
        <xsl:value-of select="."/>
        <xsl:text>&#10;</xsl:text>
      </xsl:for-each>
    </xsl:result-document>
  </xsl:template>

  <!-- UN REGISTRO DEL CONTRATO, EN TSV -->
  <xsl:function name="gbt:reg" as="xs:string">
    <xsl:param name="grupo" as="xs:string"/>
    <xsl:param name="comprobacion" as="xs:string"/>
    <xsl:param name="estado" as="xs:string"/>
    <xsl:param name="encontrado" as="xs:string?"/>
    <xsl:param name="esperado" as="xs:string?"/>
    <xsl:param name="detalle" as="xs:string?"/>
    <xsl:sequence select="string-join(($grupo, $comprobacion, $estado,
        ($encontrado, $esperado, $detalle) ! replace(string(.), '[\t\r\n]+', ' ')), '&#9;')"/>
  </xsl:function>

  <!-- UNA CADENA DEL JSON, VACÍA SI ES null O FALTA -->
  <xsl:function name="gbt:j" as="xs:string">
    <xsl:param name="valor" as="item()*"/>
    <xsl:sequence select="normalize-space(string-join($valor ! string(.), ' '))"/>
  </xsl:function>

  <!-- LOS REGISTROS DE UNA OBRA: EL LIBRO O UN CAPÍTULO. $doi-padre VACÍO
       ES EL LIBRO -->
  <xsl:function name="gbt:validar-obra" as="xs:string*">
    <xsl:param name="o" as="map(*)"/>
    <xsl:param name="g" as="xs:string"/>
    <xsl:param name="doi-padre" as="xs:string?"/>
    <xsl:variable name="es-libro" select="empty($doi-padre)"/>
    <xsl:variable name="titulos" select="array:flatten($o?titles)"/>
    <xsl:variable name="resumenes" select="array:flatten($o?abstracts)"/>
    <xsl:variable name="estado" select="gbt:j($o?workStatus)"/>
    <xsl:variable name="fecha" select="gbt:j($o?publicationDate)"/>
    <xsl:variable name="doi" select="gbt:doi(gbt:j($o?doi))"/>

    <!-- TIPO Y ESTADO -->
    <xsl:variable name="tipo" select="gbt:j($o?workType)"/>
    <xsl:sequence select="gbt:reg($g, 'Tipo', if ($es-libro and $tipo = ('MONOGRAPH', 'EDITED_BOOK', 'TEXTBOOK')
        or not($es-libro) and $tipo = 'BOOK_CHAPTER') then 'OK' else 'ERROR', $tipo,
        if ($es-libro) then 'MONOGRAPH, EDITED_BOOK o TEXTBOOK' else 'BOOK_CHAPTER', '')"/>
    <xsl:choose>
      <xsl:when test="$estado = ('ACTIVE', 'WITHDRAWN', 'SUPERSEDED') and $fecha = ''">
        <xsl:sequence select="gbt:reg($g, 'Estado y fecha', 'ERROR', concat($estado, ', sin fecha'), 'una fecha de publicación',
            'Thoth no acepta una obra publicada sin fecha')"/>
      </xsl:when>
      <xsl:when test="$estado = 'WITHDRAWN' and gbt:j($o?withdrawnDate) = ''">
        <xsl:sequence select="gbt:reg($g, 'Estado y fecha', 'ERROR', 'WITHDRAWN, sin fecha de retiro', 'la fecha de retiro',
            'gbpublisher no la guarda: hay que cargarla en Thoth antes de importar')"/>
      </xsl:when>
      <xsl:otherwise>
        <xsl:sequence select="gbt:reg($g, 'Estado y fecha', 'OK', string-join(($estado, $fecha)[. != ''], ', '), '', '')"/>
      </xsl:otherwise>
    </xsl:choose>

    <!-- TÍTULOS Y RESÚMENES -->
    <xsl:sequence select="gbt:reg($g, 'Título canónico', if (count($titulos[?canonical]) = 1) then 'OK' else 'ERROR',
        string(count($titulos[?canonical])), '1', gbt:j($titulos[?canonical][1]?fullTitle))"/>
    <xsl:variable name="sin-idioma" select="count(($titulos, $resumenes)[gbt:j(?localeCode) = ''])"/>
    <xsl:sequence select="gbt:reg($g, 'Idioma de títulos y resúmenes', if ($sin-idioma = 0) then 'OK' else 'ERROR',
        if ($sin-idioma = 0) then string-join(distinct-values(($titulos, $resumenes) ! gbt:j(?localeCode)), ', ')
        else concat($sin-idioma, ' sin localeCode'), 'un localeCode cada uno', '')"/>
    <xsl:if test="$es-libro">
      <xsl:variable name="corto" select="gbt:j($resumenes[?abstractType = 'SHORT'][1]?content)"/>
      <xsl:sequence select="if ($corto = '') then gbt:reg($g, 'Resumen corto', 'AVISO', 'ninguno', 'hasta 350 caracteres', 'Sale de la descripción del libro')
          else gbt:reg($g, 'Resumen corto', if (string-length($corto) le 350) then 'OK' else 'ERROR',
                       concat(string-length($corto), ' caracteres'), 'hasta 350', '')"/>
    </xsl:if>
    <xsl:variable name="largos" select="count($resumenes[?abstractType = 'LONG'])"/>
    <xsl:sequence select="gbt:reg($g, 'Resúmenes largos', if ($largos gt 0) then 'OK' else 'INFO', string($largos), '',
        string-join($resumenes[?abstractType = 'LONG'] ! gbt:j(?localeCode), ', '))"/>

    <!-- DOI -->
    <xsl:choose>
      <xsl:when test="$doi = ''">
        <xsl:sequence select="gbt:reg($g, 'DOI', if ($es-libro) then 'AVISO' else 'INFO', 'ninguno', '', '')"/>
      </xsl:when>
      <xsl:when test="not(gbt:doi-valido($doi))">
        <xsl:sequence select="gbt:reg($g, 'DOI', 'ERROR', $doi, '10.NNNN/…', 'Thoth rechaza un DOI con otra forma')"/>
      </xsl:when>
      <xsl:when test="not($es-libro) and $doi-padre != '' and substring-before($doi, '/') != substring-before($doi-padre, '/')">
        <xsl:sequence select="gbt:reg($g, 'DOI', 'ERROR', $doi, concat('el prefijo del libro, ', substring-before($doi-padre, '/')), '')"/>
      </xsl:when>
      <xsl:otherwise>
        <xsl:sequence select="gbt:reg($g, 'DOI', 'OK', $doi, '', '')"/>
      </xsl:otherwise>
    </xsl:choose>

    <!-- PUBLICACIONES E ISBN -->
    <xsl:variable name="publicaciones" select="array:flatten($o?publications)"/>
    <xsl:variable name="isbns" select="$publicaciones ! gbt:j(?isbn)[. != '']"/>
    <xsl:choose>
      <xsl:when test="not($es-libro)">
        <xsl:sequence select="if (empty($isbns)) then () else
            gbt:reg($g, 'ISBN', 'ERROR', string-join($isbns, ', '), 'ninguno', 'Thoth no acepta ISBN en un capítulo')"/>
      </xsl:when>
      <xsl:when test="empty($isbns)">
        <xsl:sequence select="gbt:reg($g, 'ISBN', 'AVISO', 'ninguno', 'el ISBN de cada formato', '')"/>
      </xsl:when>
      <xsl:otherwise>
        <xsl:for-each select="$publicaciones[gbt:j(?isbn) != '']">
          <xsl:sequence select="gbt:reg($g, concat('ISBN ', gbt:formato(gbt:j(?publicationType))),
              if (gbt:isbn-valido(gbt:j(?isbn))) then 'OK' else 'ERROR', gbt:j(?isbn), 'un ISBN-13 válido', '')"/>
        </xsl:for-each>
        <!-- UN ISBN POR FORMATO: EL IMPRESO Y EL PDF COMPARTEN EL SUYO (2.11.0)
             SALVO QUE EL PDF TENGA EL PROPIO (2.14.0); CUALQUIER OTRA
             REPETICIÓN ES UN ERROR -->
        <xsl:variable name="isbns-sin-pdf" select="$publicaciones[gbt:j(?publicationType) != 'PDF'] ! gbt:j(?isbn)[. != '']"/>
        <xsl:variable name="isbn-pdf" select="$publicaciones[gbt:j(?publicationType) = 'PDF'] ! gbt:j(?isbn)[. != '']"/>
        <xsl:variable name="isbn-impreso" select="$publicaciones[gbt:j(?publicationType) = ('PAPERBACK', 'HARDBACK')] ! gbt:j(?isbn)[. != '']"/>
        <xsl:choose>
          <xsl:when test="count($isbns-sin-pdf) != count(distinct-values($isbns-sin-pdf))
                          or (exists($isbn-pdf) and not($isbn-pdf = $isbn-impreso) and $isbn-pdf = $isbns-sin-pdf)">
            <xsl:sequence select="gbt:reg($g, 'ISBN repetido', 'ERROR', string-join($isbns, ', '), 'uno por formato; el PDF comparte el del impreso si no tiene el suyo', '')"/>
          </xsl:when>
          <xsl:when test="exists($isbn-pdf) and $isbn-pdf = $isbn-impreso">
            <xsl:sequence select="gbt:reg($g, 'ISBN compartido', 'AVISO', $isbn-pdf, 'impreso y PDF',
                'la regla de la Cámara del Libro; Thoth lo acepta, pero cada publicación es un producto ONIX y pueden marcarse como duplicadas: isbn-pdf en la ficha del libro')"/>
          </xsl:when>
        </xsl:choose>
      </xsl:otherwise>
    </xsl:choose>
    <xsl:if test="$es-libro">
      <xsl:sequence select="gbt:reg($g, 'Publicaciones', if (exists($publicaciones)) then 'OK' else 'AVISO',
          string-join($publicaciones ! gbt:formato(gbt:j(?publicationType)), ', '), '', '')"/>
    </xsl:if>

    <!-- DIRECCIONES Y DATOS DE LA OBRA -->
    <xsl:sequence select="gbt:reg($g, 'Página de la obra', if (matches(gbt:j($o?landingPage), '^https?://\S+$')) then 'OK' else 'AVISO',
        (gbt:j($o?landingPage)[. != ''], 'ninguna')[1], 'una URL http(s)', '')"/>
    <xsl:if test="$es-libro">
      <xsl:sequence select="gbt:reg($g, 'Tapa', if (gbt:j($o?coverUrl) != '') then 'OK' else 'AVISO', (gbt:j($o?coverUrl)[. != ''], 'ninguna')[1], '', '')"/>
      <xsl:sequence select="gbt:reg($g, 'Lugar', if (gbt:j($o?place) != '') then 'OK' else 'AVISO', (gbt:j($o?place)[. != ''], 'ninguno')[1], '', '')"/>
      <xsl:sequence select="gbt:reg($g, 'Sello', if (gbt:j($o?imprint?imprintName) != '') then 'OK' else 'ERROR',
          (gbt:j($o?imprint?imprintName)[. != ''], 'ninguno')[1], '', gbt:j($o?imprint?publisher?publisherName))"/>
      <xsl:for-each select="array:flatten($o?issues)">
        <xsl:sequence select="gbt:reg($g, concat('Serie ', ?issueOrdinal), if (gbt:j(?issueNumber) != '') then 'OK' else 'AVISO',
            gbt:j(?series?seriesName), '', if (gbt:j(?issueNumber) = '') then 'sin número entero' else concat('número ', gbt:j(?issueNumber)))"/>
      </xsl:for-each>
      <xsl:variable name="materias" select="array:flatten($o?subjects)"/>
      <xsl:variable name="codigos" select="$materias[?subjectType = ('THEMA', 'BISAC', 'BIC', 'LCC')]"/>
      <xsl:sequence select="gbt:reg($g, 'Materias', if (exists($codigos)) then 'OK' else 'AVISO',
          concat(count($codigos), ' códigos, ', count($materias[?subjectType = 'KEYWORD']), ' palabras clave'),
          'algún código Thema o BISAC', '')"/>
    </xsl:if>
    <xsl:sequence select="gbt:reg($g, 'Licencia', if (gbt:j($o?license) != '') then 'OK' else 'AVISO', (gbt:j($o?license)[. != ''], 'ninguna')[1], '', '')"/>
    <xsl:if test="not($es-libro)">
      <xsl:sequence select="gbt:reg($g, 'Páginas', if (gbt:j($o?firstPage) != '') then 'OK' else 'AVISO',
          (gbt:j($o?pageInterval)[. != ''], 'ninguna')[1], '', '')"/>
    </xsl:if>
    <xsl:variable name="idiomas" select="array:flatten($o?languages)"/>
    <xsl:sequence select="gbt:reg($g, 'Idiomas', if (exists($idiomas[gbt:j(?languageCode) != ''])) then 'OK' else 'ERROR',
        string-join($idiomas ! concat(gbt:j(?languageCode), ' ', gbt:j(?languageRelation)), ', '), '', '')"/>

    <!-- CONTRIBUCIONES -->
    <xsl:variable name="contribuciones" select="array:flatten($o?contributions)"/>
    <xsl:sequence select="gbt:reg($g, 'Contribuciones', if (exists($contribuciones)) then 'OK' else 'INFO', string(count($contribuciones)), '',
        concat('Con ORCID: ', count($contribuciones[gbt:j(?contributor?orcid) != '']),
               '. Con biografía: ', count($contribuciones[array:size(?biographies) gt 0])))"/>
    <xsl:for-each select="$contribuciones">
      <xsl:variable name="quien" select="(gbt:j(?fullName)[. != ''], concat('n.º ', ?contributionOrdinal))[1]"/>
      <xsl:if test="gbt:j(?lastName) = '' or gbt:j(?fullName) = ''">
        <xsl:sequence select="gbt:reg($g, concat('Contribución ', ?contributionOrdinal), 'ERROR', 'sin apellido o sin nombre completo', '', '')"/>
      </xsl:if>
      <xsl:variable name="orcid" select="gbt:orcid-id(gbt:j(?contributor?orcid))"/>
      <xsl:if test="$orcid != '' and not(gbt:orcid-valido($orcid))">
        <xsl:sequence select="gbt:reg($g, concat('ORCID de ', $quien), 'ERROR', $orcid, 'un ORCID válido', '')"/>
      </xsl:if>
      <xsl:for-each select="array:flatten(?affiliations)">
        <xsl:variable name="ror" select="gbt:ror-id(gbt:j(?institution?ror))"/>
        <xsl:if test="$ror != '' and not(gbt:ror-valido($ror))">
          <xsl:sequence select="gbt:reg($g, concat('ROR de ', $quien), 'ERROR', $ror, 'un ROR (0 y 8 caracteres)', gbt:j(?institution?institutionName))"/>
        </xsl:if>
      </xsl:for-each>
    </xsl:for-each>

    <!-- REFERENCIAS: THOTH EXIGE DOI O TEXTO EN CADA UNA -->
    <xsl:variable name="referencias" select="array:flatten($o?references)"/>
    <xsl:if test="exists($referencias)">
      <xsl:variable name="vacias" select="$referencias[gbt:j(?doi) = '' and gbt:j(?unstructuredCitation) = '']"/>
      <xsl:sequence select="gbt:reg($g, 'Referencias', if (exists($vacias)) then 'ERROR' else 'OK', string(count($referencias)),
          'DOI o texto en cada una', concat('Con DOI: ', count($referencias[gbt:j(?doi) != ''])))"/>
    </xsl:if>

    <!-- FINANCIAMIENTO (2.12.0): UNA FILA POR FINANCIADOR, CON SU IDENTIFICADOR -->
    <xsl:for-each select="array:flatten($o?fundings)">
      <xsl:variable name="nombre" select="gbt:j(?institution?institutionName)"/>
      <xsl:variable name="ror" select="gbt:ror-id(gbt:j(?institution?ror))"/>
      <xsl:variable name="funder" select="gbt:doi(gbt:j(?institution?institutionDoi))"/>
      <xsl:sequence select="gbt:reg($g, concat('Financiamiento ', position()),
          if ($ror != '' and not(gbt:ror-valido($ror))) then 'ERROR'
          else if ($funder != '' and not(gbt:doi-valido($funder))) then 'ERROR'
          else if ($ror = '' and $funder = '') then 'AVISO' else 'OK',
          string-join(($nombre, gbt:j(?grantNumber))[. != ''], ' · '),
          'ROR o Funder ID', string-join(($ror, $funder)[. != ''], ' '))"/>
    </xsl:for-each>
  </xsl:function>

  <!-- LOS CONTROLES DEL FINANCIAMIENTO DE UN info (ESQUEMA 2.12.0): UN ROR
       O UN FUNDER ID MAL FORMADO FRENA (THOTH LOS VALIDA AL CREAR LA
       INSTITUCIÓN); SIN IDENTIFICADOR VA, CON AVISO: LA INSTITUCIÓN SE BUSCA
       POR NOMBRE -->
  <xsl:function name="gbt:verificar-financiamiento" as="xs:string*">
    <xsl:param name="info" as="element()"/>
    <xsl:param name="donde" as="xs:string"/>
    <xsl:for-each select="$info/db:biblioset[@role = 'financiamiento']">
      <xsl:variable name="nombre" select="gbt:texto(db:orgname)"/>
      <xsl:variable name="ror" select="normalize-space(db:biblioid[@otherclass = 'ror'][1])"/>
      <xsl:variable name="funder" select="gbt:doi(db:biblioid[@otherclass = 'funder-id'][1])"/>
      <xsl:if test="$ror != '' and not(gbt:ror-valido(gbt:ror-id($ror)))">
        <xsl:sequence select="concat('freno&#9;', $donde, ': el ROR del financiador ', $nombre, ' (', $ror, ') no tiene la forma de ROR')"/>
      </xsl:if>
      <xsl:if test="$funder != '' and not(gbt:doi-valido($funder) and starts-with($funder, '10.13039/'))">
        <xsl:sequence select="concat('freno&#9;', $donde, ': el Funder ID del financiador ', $nombre, ' (', $funder, ') no es un DOI 10.13039/…')"/>
      </xsl:if>
      <xsl:if test="$ror = '' and $funder = ''">
        <xsl:sequence select="concat('aviso&#9;', $donde, ': el financiador ', $nombre, ' no tiene ROR ni Funder ID: Thoth busca la institución por el nombre')"/>
      </xsl:if>
    </xsl:for-each>
  </xsl:function>

  <!-- LOS CONTROLES DE LAS PERSONAS DE UN info: ORCID, ROR Y LOS ROLES QUE
       NO VAN O VAN DISTINTO -->
  <xsl:function name="gbt:verificar-personas" as="xs:string*">
    <xsl:param name="info" as="element()"/>
    <xsl:param name="donde" as="xs:string"/>
    <xsl:for-each select="$info/(db:author | db:editor | db:othercredit)">
      <xsl:variable name="nombre" select="gbt:texto((db:personname, db:orgname)[1])"/>
      <xsl:variable name="orcid" select="gbt:orcid-id(db:uri[@type = 'orcid'][1])"/>
      <xsl:if test="$orcid != '' and not(gbt:orcid-valido($orcid))">
        <xsl:sequence select="concat('freno&#9;', $donde, ': el ORCID de ', $nombre, ' (', $orcid, ') no es válido: falla la forma o el dígito de control')"/>
      </xsl:if>
      <xsl:for-each select=".//db:otheraddr[@role = 'ror'][normalize-space() != '']">
        <xsl:if test="not(gbt:ror-valido(gbt:ror-id(.)))">
          <xsl:sequence select="concat('freno&#9;', $donde, ': el ROR de la afiliación de ', $nombre, ' (', normalize-space(.), ') no tiene la forma de ROR')"/>
        </xsl:if>
      </xsl:for-each>
    </xsl:for-each>
    <xsl:for-each select="$info/db:author[db:orgname] | $info/db:authorgroup/db:collab">
      <xsl:sequence select="concat('aviso&#9;', $donde, ': «', gbt:texto(db:orgname), '» es un autor corporativo: va como contribución con el nombre entero en el apellido')"/>
    </xsl:for-each>
    <!-- THOTH NO TIENE ESE ROL: VA EN LA DESCRIPCIÓN DE LA COLECCIÓN
         (gbt:direccion-coleccion), SOLO SI gbpublisher LA CREA -->
    <xsl:variable name="coleccion" select="gbt:coleccion-principal($info)"/>
    <xsl:for-each select="$info/db:othercredit[@otherclass = 'director-coleccion']">
      <xsl:sequence select="if (exists($coleccion))
          then concat('aviso&#9;', $donde, ': ', gbt:texto(db:personname), ' (dirección de colección) va en la descripción de «', gbt:texto($coleccion/db:title),
              '» si gbpublisher crea la colección en Thoth; si ya estaba, cárguelo en su descripción en la web de Thoth')
          else concat('aviso&#9;', $donde, ': ', gbt:texto(db:personname), ' (dirección de colección) no va: Thoth no tiene ese rol y el libro no tiene colección')"/>
    </xsl:for-each>
    <xsl:if test="$info/db:author/db:personname/db:othername[@role = 'anonymous']">
      <xsl:sequence select="concat('aviso&#9;', $donde, ': autoría anónima: no va ninguna contribución por ella')"/>
    </xsl:if>
  </xsl:function>

  <!-- ==================================================================
       RAÍZ: LA OBRA
       ================================================================== -->
  <xsl:template match="/">
    <xsl:variable name="json" as="element(fn:map)">
      <fn:map>
        <xsl:sequence select="gbt:s('jsonGeneratedAt', $generado)"/>
        <xsl:sequence select="gbt:s('workStatus', $estado)"/>
        <xsl:sequence select="gbt:s('workType', gbt:tipo-obra(normalize-space($info/db:bibliomisc[@role = 'tipo-libro'][1])))"/>
        <fn:null key="reference"/>
        <xsl:sequence select="gbt:n('edition', $info/db:edition[@role = 'numeric'][1])"/>
        <xsl:sequence select="gbt:s('doi', if ($doi-libro = '') then '' else concat('https://doi.org/', $doi-libro))"/>
        <xsl:sequence select="gbt:s('publicationDate', $fecha)"/>
        <fn:null key="withdrawnDate"/>
        <xsl:sequence select="gbt:s('license', $licencia)"/>
        <fn:null key="copyrightHolder"/>
        <xsl:sequence select="gbt:s('place', string-join(($info/db:publisher[1]/db:address/(db:city, db:country))
            [normalize-space() != ''] ! normalize-space(), ', '))"/>
        <xsl:sequence select="gbt:n('pageCount', $info/db:bibliomisc[@role = 'numero-paginas'][1])"/>
        <xsl:sequence select="gbt:cuentas($book)"/>
        <xsl:sequence select="gbt:s('landingPage', $url-libro)"/>
        <xsl:variable name="tapa" select="tokenize(normalize-space($info/db:mediaobject[@role = 'tapa'][1]//db:imagedata/@fileref), '/')[last()]"/>
        <xsl:sequence select="gbt:s('coverUrl', if ($url-libro != '' and $tapa != '') then concat($url-libro, 'assets/media/', $tapa) else '')"/>
        <xsl:sequence select="gbt:s('coverCaption', gbt:texto($info/db:mediaobject[@role = 'tapa'][1]/db:textobject))"/>
        <!-- gbpTapa NO ES DE THOTH (COMO gbpPieza): EL ARCHIVO DE LA TAPA,
             RELATIVO A LA CARPETA DEL PROYECTO, PARA QUE enviar_thoth.py LO
             SUBA AL CDN SI LA CUENTA TIENE cdnWrite. EL fileref DEL CANÓNICO
             ES RELATIVO A jats/ -->
        <xsl:variable name="ref-tapa" select="normalize-space($info/db:mediaobject[@role = 'tapa'][1]//db:imagedata/@fileref)"/>
        <xsl:sequence select="gbt:s('gbpTapa', if ($ref-tapa = '') then '' else if (starts-with($ref-tapa, '../')) then substring($ref-tapa, 4) else concat('jats/', $ref-tapa))"/>
        <!-- EL SUMARIO, CON LAS PARTES (TOBY, 13/12; TARJETA DEL 15/12/2026).
             LO ESCRIBE gbpublisher: EN EL REENVÍO PISA EL DE LA WEB -->
        <xsl:sequence select="gbt:s('toc', gbt:toc())"/>

        <!-- TÍTULOS: EL DEL LIBRO, CANÓNICO; EL ORIGINAL DE UNA TRADUCCIÓN, EN SU IDIOMA -->
        <fn:array key="titles">
          <xsl:sequence select="gbt:titulo($info/db:title, $info/db:subtitle, string($book/@xml:lang), true())"/>
          <!-- EL SUBTÍTULO ORIGINAL (ESQUEMA 2.10.0) VA EN SU CAMPO, NO DENTRO DEL TÍTULO -->
          <xsl:for-each select="$info/db:bibliomisc[@role = 'titulo-original'][normalize-space() != ''][gbt:locale(@xml:lang) != '']">
            <xsl:sequence select="gbt:titulo(., $info/db:bibliomisc[@role = 'subtitulo-original'][1], string(@xml:lang), false())"/>
          </xsl:for-each>
        </fn:array>

        <fn:array key="abstracts">
          <xsl:if test="gbt:texto($info/db:bibliomisc[@role = 'descripcion'][1]) != ''">
            <xsl:sequence select="gbt:resumen($info/db:bibliomisc[@role = 'descripcion'][1], string($book/@xml:lang), 'SHORT', true())"/>
          </xsl:if>
          <xsl:sequence select="gbt:resumenes($info, string($book/@xml:lang))"/>
        </fn:array>

        <!-- EL SELLO: LA EDITORIAL PRINCIPAL; LA INSTITUCIÓN EDITORA, SI LA HAY, ES LA PUBLISHER -->
        <fn:map key="imprint">
          <xsl:sequence select="gbt:s('imprintName', gbt:texto($info/db:publisher[1]/db:publishername))"/>
          <fn:map key="publisher">
            <xsl:sequence select="gbt:s('publisherName', (gbt:texto($info/db:publisher[1]/db:address/db:orgname)[. != ''],
                gbt:texto($info/db:publisher[1]/db:publishername))[1])"/>
          </fn:map>
        </fn:map>

        <!-- COLECCIÓN Y SERIE -->
        <fn:array key="issues">
          <xsl:for-each select="$info/db:biblioset[@relation = ('series', 'subseries')]">
            <fn:map>
              <!-- issueOrdinal ES EL LUGAR DEL LIBRO EN LA SERIE, ÚNICO EN ELLA: EL
                   NÚMERO EN LA COLECCIÓN; SIN NÚMERO, LA POSICIÓN (YA AVISADO EN verificar).
                   INFORME DE THOTH DEL 13/12/2026, FILAS 7 Y 8 -->
              <xsl:sequence select="gbt:n('issueOrdinal', (gbt:numero(string(db:volumenum)), position())[1])"/>
              <xsl:sequence select="gbt:n('issueNumber', gbt:numero(string(db:volumenum)))"/>
              <fn:map key="series">
                <fn:string key="seriesType">BOOK_SERIES</fn:string>
                <xsl:sequence select="gbt:s('seriesName', gbt:texto(db:title))"/>
                <xsl:sequence select="gbt:s('issnPrint', normalize-space(db:biblioid[@class = 'issn'][1]))"/>
                <fn:null key="issnDigital"/>
                <fn:null key="seriesUrl"/>
                <xsl:sequence select="gbt:s('seriesDescription', if (. is gbt:coleccion-principal($info)) then gbt:direccion-coleccion($info) else '')"/>
              </fn:map>
            </fn:map>
          </xsl:for-each>
        </fn:array>

        <xsl:sequence select="gbt:contribuciones($info, string($book/@xml:lang))"/>

        <!-- IDIOMAS: LOS DE PUBLICACIÓN; EN UNA TRADUCCIÓN, EL DEL TÍTULO ORIGINAL -->
        <fn:array key="languages">
          <xsl:variable name="original" select="gbt:idioma($info/db:bibliomisc[@role = 'titulo-original'][1]/@xml:lang)"/>
          <xsl:variable name="publicacion" select="distinct-values((
              tokenize(normalize-space($info/db:bibliomisc[@role = 'idiomas-publicacion'][1]), '\s*,\s*') ! gbt:idioma(.),
              gbt:idioma($book/@xml:lang))[. != ''])"/>
          <xsl:for-each select="$publicacion">
            <fn:map>
              <fn:string key="languageCode"><xsl:value-of select="."/></fn:string>
              <fn:string key="languageRelation"><xsl:value-of select="if ($original != '') then 'TRANSLATED_INTO' else 'ORIGINAL'"/></fn:string>
            </fn:map>
          </xsl:for-each>
          <xsl:if test="$original != ''">
            <fn:map>
              <fn:string key="languageCode"><xsl:value-of select="$original"/></fn:string>
              <fn:string key="languageRelation">TRANSLATED_FROM</fn:string>
            </fn:map>
          </xsl:if>
        </fn:array>

        <!-- PUBLICACIONES: UN ISBN POR FORMATO (ESQUEMA 2.11.0). EL IMPRESO Y
             EL PDF COMPARTEN EL role="print"; EL EPUB LLEVA EL role="epub".
             EL IMPRESO EXISTE SI TIENE ISBN; SU TIPO SALE DE LA ENCUADERNACIÓN
             (SIN CARGAR: PAPERBACK, CON AVISO EN comprobar) -->
        <fn:array key="publications">
          <xsl:variable name="isbn-p" select="normalize-space($info/db:biblioid[@class = 'isbn'][@role = 'print'][1])"/>
          <xsl:variable name="isbn-epub" select="normalize-space($info/db:biblioid[@class = 'isbn'][@role = 'epub'][1])"/>
          <xsl:variable name="encuadernacion" select="normalize-space($info/db:bibliomisc[@role = 'encuadernacion'][1])"/>
          <xsl:variable name="pdf" select="normalize-space($info/db:bibliomisc[@role = 'url-descarga-pdf'][1])"/>
          <xsl:variable name="epub" select="normalize-space($info/db:bibliomisc[@role = 'url-descarga-epub'][1])"/>
          <xsl:if test="$isbn-p != ''">
            <xsl:sequence select="gbt:publicacion(if ($encuadernacion = 'tapa_dura') then 'HARDBACK' else 'PAPERBACK', $isbn-p, '', '')"/>
          </xsl:if>
          <!-- EL PDF CON SU ISBN SI LO TIENE (2.14.0); SI NO, EL DEL IMPRESO -->
          <xsl:variable name="isbn-pdf" select="normalize-space($info/db:biblioid[@class = 'isbn'][@role = 'pdf'][1])"/>
          <xsl:if test="$pdf != ''">
            <xsl:sequence select="gbt:publicacion('PDF', if ($isbn-pdf != '') then $isbn-pdf else $isbn-p, $url-libro, $pdf)"/>
          </xsl:if>
          <xsl:if test="$isbn-epub != '' or $epub != ''">
            <xsl:sequence select="gbt:publicacion('EPUB', $isbn-epub, $url-libro, $epub)"/>
          </xsl:if>
          <xsl:if test="$url-libro != ''">
            <xsl:sequence select="gbt:publicacion('HTML', '', $url-libro, $url-libro)"/>
          </xsl:if>
        </fn:array>

        <!-- MATERIAS: THEMA Y BISAC EN SU ORDEN (EL PRIMERO ES EL PRINCIPAL: ORDINAL 1,
             EL MAIN SUBJECT DE ONIX); LAS PALABRAS CLAVE Y LAS ÁREAS DE gbpublisher COMO CUSTOM -->
        <fn:array key="subjects">
          <xsl:sequence select="gbt:codigos($info/db:subjectset[@scheme = 'thema']//db:subjectterm, 'THEMA')"/>
          <xsl:sequence select="gbt:codigos($info/db:subjectset[@scheme = 'bisac']//db:subjectterm, 'BISAC')"/>
          <xsl:sequence select="gbt:materias($info/db:keywordset[1]/db:keyword,
              $info/db:subjectset[@scheme = ('area-conocimiento', 'disciplina', 'subdisciplina')]//db:subjectterm)"/>
        </fn:array>

        <!-- FINANCIAMIENTO DEL LIBRO (libro_financiamiento, 2.12.0) -->
        <fn:array key="fundings">
          <xsl:sequence select="gbt:fundings($info)"/>
        </fn:array>

        <!-- LAS PIEZAS -->
        <fn:array key="relations">
          <xsl:for-each select="$piezas">
            <fn:map>
              <fn:string key="relationType">HAS_CHILD</fn:string>
              <xsl:sequence select="gbt:n('relationOrdinal', position())"/>
              <!-- LA CLAVE LOCAL DE LA PIEZA (cap-<id_capitulo>): NO ES DE THOTH
                   Y NO SE ENVÍA. enviar_thoth.py LA USA PARA ANOTAR EN
                   thoth_registro QUÉ OBRA DE THOTH ES CADA PIEZA (2.13.0) -->
              <fn:string key="gbpPieza"><xsl:value-of select="@xml:id"/></fn:string>
              <xsl:apply-templates select="." mode="pieza"/>
            </fn:map>
          </xsl:for-each>
        </fn:array>

        <!-- LA BIBLIOGRAFÍA CONSOLIDADA, SI LA HAY: TODA EN EL LIBRO (TOBY, 15/12) -->
        <fn:array key="references">
          <xsl:if test="exists($book//db:bibliography[empty(ancestor::*[matches(@xml:id, '^cap-[0-9]+$')])])">
            <xsl:sequence select="gbt:referencias('libro', $book)"/>
          </xsl:if>
        </fn:array>
      </fn:map>
    </xsl:variable>
    <xsl:value-of select="xml-to-json($json, map {'indent': true()})"/>
  </xsl:template>

  <!-- ==================================================================
       UNA PIEZA COMO relatedWork (BOOK_CHAPTER)
       ================================================================== -->
  <xsl:template match="*" mode="pieza">
    <xsl:variable name="i" select="db:info"/>
    <xsl:variable name="idioma" select="(gbt:idioma-pieza(.)[gbt:locale(.) != ''], string($book/@xml:lang))[1]"/>
    <xsl:variable name="doi" select="gbt:doi($i/db:biblioid[@class = 'doi'][1])"/>
    <xsl:variable name="paginas" select="tokenize(normalize-space($i/db:bibliomisc[@role = 'paginas'][1]), '\s*[\-–]\s*')"/>
    <xsl:variable name="original" select="gbt:idioma($i/db:bibliomisc[@role = 'idioma-original'][1])"/>
    <fn:map key="relatedWork">
      <fn:string key="workType">BOOK_CHAPTER</fn:string>
      <xsl:sequence select="gbt:n('edition', ())"/>
      <xsl:sequence select="gbt:s('doi', if ($doi = '') then '' else concat('https://doi.org/', $doi))"/>
      <xsl:sequence select="gbt:s('publicationDate', $fecha)"/>
      <fn:null key="withdrawnDate"/>
      <xsl:sequence select="gbt:s('workStatus', $estado)"/>
      <xsl:sequence select="gbt:s('license', (normalize-space(($i/db:legalnotice[@role = 'licencia']//db:link/@xlink:href)[1])[. != ''], $licencia)[1])"/>
      <xsl:sequence select="gbt:s('copyrightHolder', gbt:texto($i/db:copyright/db:holder))"/>
      <fn:null key="generalNote"/>
      <fn:null key="place"/>
      <xsl:sequence select="gbt:s('firstPage', $paginas[1])"/>
      <xsl:sequence select="gbt:s('lastPage', $paginas[2])"/>
      <xsl:sequence select="gbt:n('pageCount', $i/db:bibliomisc[@role = 'numero-paginas'][1])"/>
      <xsl:sequence select="gbt:cuentas(.)"/>
      <xsl:sequence select="gbt:s('pageInterval', if (count($paginas) = 2) then concat($paginas[1], '–', $paginas[2]) else '')"/>
      <xsl:sequence select="gbt:s('landingPage', if ($url-libro = '') then '' else concat($url-libro, 'h-', gbt:archivo(.), '.html'))"/>
      <fn:array key="titles">
        <xsl:sequence select="gbt:titulo($i/db:title, $i/db:subtitle, $idioma, true())"/>
        <!-- EL TÍTULO ORIGINAL DE UNA PIEZA TRADUCIDA, EN SU IDIOMA, CON SU
             SUBTÍTULO EN EL CAMPO PROPIO (ESQUEMA 2.10.0; ANTES titulo-traducido) -->
        <xsl:for-each select="$i/db:bibliomisc[@role = 'titulo-original'][normalize-space() != ''][gbt:locale(@xml:lang) != '']">
          <xsl:sequence select="gbt:titulo(., $i/db:bibliomisc[@role = 'subtitulo-original'][1], string(@xml:lang), false())"/>
        </xsl:for-each>
      </fn:array>
      <fn:array key="abstracts">
        <xsl:sequence select="gbt:resumenes($i, $idioma)"/>
      </fn:array>
      <fn:map key="imprint">
        <fn:null key="crossmarkDoi"/>
        <fn:map key="publisher">
          <xsl:sequence select="gbt:s('publisherName', (gbt:texto($info/db:publisher[1]/db:address/db:orgname)[. != ''],
              gbt:texto($info/db:publisher[1]/db:publishername))[1])"/>
        </fn:map>
      </fn:map>
      <xsl:sequence select="gbt:contribuciones($i, $idioma)"/>
      <fn:array key="languages">
        <fn:map>
          <fn:string key="languageCode"><xsl:value-of select="gbt:idioma($idioma)"/></fn:string>
          <fn:string key="languageRelation"><xsl:value-of select="if ($original != '') then 'TRANSLATED_INTO' else 'ORIGINAL'"/></fn:string>
        </fn:map>
        <xsl:if test="$original != ''">
          <fn:map>
            <fn:string key="languageCode"><xsl:value-of select="$original"/></fn:string>
            <fn:string key="languageRelation">TRANSLATED_FROM</fn:string>
          </fn:map>
        </xsl:if>
      </fn:array>
      <fn:array key="publications"/>
      <fn:array key="subjects">
        <!-- LAS PALABRAS CLAVE DEL IDIOMA DE LA PIEZA, SI NO LAS PRIMERAS -->
        <xsl:sequence select="gbt:materias(($i/db:keywordset[@xml:lang = $idioma], $i/db:keywordset)[1]/db:keyword, ())"/>
      </fn:array>
      <!-- FINANCIAMIENTO DE LA PIEZA (capitulo_financiamiento, 2.12.0) -->
      <fn:array key="fundings">
        <xsl:sequence select="gbt:fundings($i)"/>
      </fn:array>
      <!-- LA BIBLIOGRAFÍA PROPIA DE LA PIEZA (POR CAPÍTULO) -->
      <fn:array key="references">
        <xsl:if test="gbt:marca-pieza(.) != ''">
          <xsl:sequence select="gbt:referencias(gbt:marca-pieza(.), .)"/>
        </xsl:if>
      </fn:array>
    </fn:map>
  </xsl:template>

  <!-- ==================================================================
       FUNCIONES: PARTES DE LA OBRA
       ================================================================== -->

  <xsl:function name="gbt:titulo" as="element(fn:map)">
    <xsl:param name="titulo" as="element()?"/>
    <xsl:param name="subtitulo" as="element()?"/>
    <xsl:param name="idioma" as="xs:string"/>
    <xsl:param name="canonico" as="xs:boolean"/>
    <xsl:variable name="t" select="gbt:texto($titulo)"/>
    <xsl:variable name="s" select="gbt:texto($subtitulo)"/>
    <fn:map>
      <xsl:sequence select="gbt:s('localeCode', gbt:locale($idioma))"/>
      <xsl:sequence select="gbt:s('fullTitle', if ($s = '') then $t else concat($t, ': ', $s))"/>
      <xsl:sequence select="gbt:s('title', $t)"/>
      <xsl:sequence select="gbt:s('subtitle', $s)"/>
      <xsl:sequence select="gbt:b('canonical', $canonico)"/>
    </fn:map>
  </xsl:function>

  <xsl:function name="gbt:resumen" as="element(fn:map)">
    <xsl:param name="nodo" as="element()"/>
    <xsl:param name="idioma" as="xs:string"/>
    <xsl:param name="tipo" as="xs:string"/>
    <xsl:param name="canonico" as="xs:boolean"/>
    <fn:map>
      <xsl:sequence select="gbt:s('content', gbt:texto($nodo))"/>
      <xsl:sequence select="gbt:s('localeCode', gbt:locale($idioma))"/>
      <fn:string key="abstractType"><xsl:value-of select="$tipo"/></fn:string>
      <xsl:sequence select="gbt:b('canonical', $canonico)"/>
    </fn:map>
  </xsl:function>

  <!-- LOS RESÚMENES LARGOS: CANÓNICO EL DEL IDIOMA DE LA OBRA (O EL PRIMERO);
       LOS DEMÁS, CON SU IDIOMA, NO CANÓNICOS -->
  <xsl:function name="gbt:resumenes" as="element(fn:map)*">
    <xsl:param name="info" as="element()"/>
    <xsl:param name="idioma" as="xs:string"/>
    <xsl:variable name="todos" select="$info/db:abstract[gbt:texto(.) != '']"/>
    <xsl:variable name="principal" select="($todos[@xml:lang = $idioma], $todos[not(@xml:lang)], $todos)[1]"/>
    <xsl:for-each select="$todos">
      <xsl:sequence select="gbt:resumen(., (@xml:lang, $idioma)[1], 'LONG', . is $principal)"/>
    </xsl:for-each>
  </xsl:function>

  <xsl:function name="gbt:contribuciones" as="element(fn:array)">
    <xsl:param name="info" as="element()"/>
    <xsl:param name="idioma" as="xs:string"/>
    <fn:array key="contributions">
      <xsl:for-each select="gbt:contribuyentes($info)">
        <xsl:variable name="rol" select="gbt:rol(.)"/>
        <xsl:variable name="org" select="gbt:texto(db:orgname)"/>
        <xsl:variable name="nombre" select="gbt:texto(db:personname/db:firstname)"/>
        <xsl:variable name="apellido" select="if ($org != '') then $org else gbt:texto(db:personname/db:surname)"/>
        <fn:map>
          <fn:string key="contributionType"><xsl:value-of select="$rol"/></fn:string>
          <xsl:sequence select="gbt:s('firstName', $nombre)"/>
          <xsl:sequence select="gbt:s('lastName', $apellido)"/>
          <xsl:sequence select="gbt:s('fullName', normalize-space(concat($nombre, ' ', $apellido)))"/>
          <xsl:sequence select="gbt:b('mainContribution', $rol = ('AUTHOR', 'EDITOR'))"/>
          <fn:array key="biographies">
            <xsl:for-each select="db:personblurb[@role = 'biografia'][gbt:texto(.) != '']">
              <fn:map>
                <xsl:sequence select="gbt:s('content', gbt:texto(.))"/>
                <xsl:sequence select="gbt:b('canonical', position() = 1)"/>
                <xsl:sequence select="gbt:s('localeCode', gbt:locale($idioma))"/>
              </fn:map>
            </xsl:for-each>
          </fn:array>
          <xsl:sequence select="gbt:n('contributionOrdinal', position())"/>
          <fn:map key="contributor">
            <xsl:variable name="orcid" select="gbt:orcid-id(db:uri[@type = 'orcid'][1])"/>
            <xsl:sequence select="gbt:s('orcid', if ($orcid = '') then '' else concat('https://orcid.org/', $orcid))"/>
            <fn:null key="website"/>
          </fn:map>
          <fn:array key="affiliations">
            <xsl:for-each select="db:affiliation[gbt:texto(db:orgname) != '']">
              <xsl:variable name="ror" select="gbt:ror-id(.//db:otheraddr[@role = 'ror'][1])"/>
              <fn:map>
                <fn:null key="position"/>
                <xsl:sequence select="gbt:n('affiliationOrdinal', position())"/>
                <fn:map key="institution">
                  <xsl:sequence select="gbt:s('institutionName', gbt:texto(db:orgname))"/>
                  <fn:null key="institutionDoi"/>
                  <xsl:sequence select="gbt:s('ror', if ($ror = '') then '' else concat('https://ror.org/', $ror))"/>
                  <fn:null key="countryCode"/>
                </fn:map>
              </fn:map>
            </xsl:for-each>
          </fn:array>
        </fn:map>
      </xsl:for-each>
    </fn:array>
  </xsl:function>

  <!-- LOS FINANCIADORES DE UN LIBRO O DE UNA PIEZA (ESQUEMA 2.12.0): UN
       biblioset role="financiamiento" POR FINANCIADOR, EN SU ORDEN. LAS CLAVES
       EN EL ORDEN DEL FRAGMENTO Funding DE thoth-client (queries.graphql,
       v1.19.0). EL ROR VA COMO URL Y EL FUNDER ID COMO DOI CON RESOLVEDOR,
       COMO EL DOI DE LA OBRA. program, projectName Y projectShortname: SIN
       DATO EN gbpublisher -->
  <xsl:function name="gbt:fundings" as="element(fn:map)*">
    <xsl:param name="i" as="element()?"/>
    <xsl:for-each select="$i/db:biblioset[@role = 'financiamiento'][gbt:texto(db:orgname) != '']">
      <xsl:variable name="ror" select="gbt:ror-id(db:biblioid[@otherclass = 'ror'][1])"/>
      <xsl:variable name="funder" select="gbt:doi(db:biblioid[@otherclass = 'funder-id'][1])"/>
      <fn:map>
        <fn:null key="program"/>
        <fn:null key="projectName"/>
        <fn:null key="projectShortname"/>
        <xsl:sequence select="gbt:s('grantNumber', normalize-space(db:biblioid[@otherclass = 'numero-proyecto'][1]))"/>
        <fn:map key="institution">
          <xsl:sequence select="gbt:s('institutionName', gbt:texto(db:orgname))"/>
          <xsl:sequence select="gbt:s('institutionDoi', if ($funder = '') then '' else concat('https://doi.org/', $funder))"/>
          <xsl:sequence select="gbt:s('ror', if ($ror = '') then '' else concat('https://ror.org/', $ror))"/>
          <fn:null key="countryCode"/>
        </fn:map>
      </fn:map>
    </xsl:for-each>
  </xsl:function>

  <!-- EL NOMBRE DE UN FORMATO EN EL INFORME DE COMPROBACIÓN: LA LEYENDA ES
       NUESTRA; ENTRE PARÉNTESIS VA EL VALOR DE THOTH (PublicationType), QUE
       ES EL QUE LLEVA EL JSON Y NO SE TRADUCE -->
  <xsl:function name="gbt:formato" as="xs:string">
    <xsl:param name="tipo" as="xs:string"/>
    <xsl:variable name="nombre" select="
        if ($tipo = 'PAPERBACK') then 'impreso, rústica'
        else if ($tipo = 'HARDBACK') then 'impreso, tapa dura'
        else if ($tipo = 'PDF') then 'PDF de pantalla'
        else if ($tipo = 'EPUB') then 'EPUB'
        else if ($tipo = 'HTML') then 'HTML'
        else ''"/>
    <xsl:sequence select="if ($nombre = ('', $tipo)) then $tipo else concat($nombre, ' (', $tipo, ')')"/>
  </xsl:function>

  <xsl:function name="gbt:publicacion" as="element(fn:map)">
    <xsl:param name="tipo" as="xs:string"/>
    <xsl:param name="isbn" as="xs:string"/>
    <xsl:param name="pagina" as="xs:string"/>
    <xsl:param name="texto" as="xs:string"/>
    <fn:map>
      <fn:string key="publicationType"><xsl:value-of select="$tipo"/></fn:string>
      <xsl:sequence select="gbt:s('isbn', $isbn)"/>
      <fn:array key="prices"/>
      <fn:array key="locations">
        <xsl:if test="$pagina != '' or $texto != ''">
          <fn:map>
            <xsl:sequence select="gbt:s('landingPage', $pagina)"/>
            <xsl:sequence select="gbt:s('fullTextUrl', $texto)"/>
            <fn:string key="locationPlatform">PUBLISHER_WEBSITE</fn:string>
            <fn:boolean key="canonical">true</fn:boolean>
          </fn:map>
        </xsl:if>
      </fn:array>
    </fn:map>
  </xsl:function>

  <!-- LAS PALABRAS CLAVE (KEYWORD) Y LAS ÁREAS (CUSTOM), CADA TIPO CON SU
       ORDINAL. UNA PALABRA CLAVE CON «;» ADENTRO SE PARTE: ES UN DATO MAL
       CARGADO (EL SEPARADOR ES LA COMA), PERO THOTH NO DEBE RECIBIRLO PEGADO -->
  <!-- LOS CÓDIGOS DE UN ESQUEMA (THEMA O BISAC), SIN REPETIDOS, CON SU ORDINAL -->
  <xsl:function name="gbt:codigos" as="element(fn:map)*">
    <xsl:param name="terminos" as="element()*"/>
    <xsl:param name="tipo" as="xs:string"/>
    <xsl:for-each select="distinct-values($terminos ! normalize-space(.)[. != ''])">
      <fn:map>
        <fn:string key="subjectCode"><xsl:value-of select="."/></fn:string>
        <fn:string key="subjectType"><xsl:value-of select="$tipo"/></fn:string>
        <xsl:sequence select="gbt:n('subjectOrdinal', position())"/>
      </fn:map>
    </xsl:for-each>
  </xsl:function>

  <xsl:function name="gbt:materias" as="element(fn:map)*">
    <xsl:param name="claves" as="element()*"/>
    <xsl:param name="areas" as="element()*"/>
    <xsl:variable name="k" select="distinct-values($claves ! tokenize(gbt:texto(.), '\s*;\s*')[. != ''])"/>
    <xsl:variable name="a" select="distinct-values($areas ! gbt:texto(.)[. != ''])"/>
    <xsl:for-each select="$a">
      <fn:map>
        <fn:string key="subjectCode"><xsl:value-of select="."/></fn:string>
        <fn:string key="subjectType">CUSTOM</fn:string>
        <xsl:sequence select="gbt:n('subjectOrdinal', position())"/>
      </fn:map>
    </xsl:for-each>
    <xsl:for-each select="$k">
      <fn:map>
        <fn:string key="subjectCode"><xsl:value-of select="."/></fn:string>
        <fn:string key="subjectType">KEYWORD</fn:string>
        <xsl:sequence select="gbt:n('subjectOrdinal', position())"/>
      </fn:map>
    </xsl:for-each>
  </xsl:function>

</xsl:stylesheet>
