<?xml version="1.0" encoding="UTF-8"?>
<!--
  ============================================================
  cita-estructurada-comun.xsl
  ============================================================
  PROPÓSITO : LA REFERENCIA BIBLIOGRÁFICA EN CAMPOS: QUÉ DATO DEL
              <biblioentry> DEL CANÓNICO (LO ESCRIBE m_XML DESDE EL
              .bib) ES EL AUTOR, LA REVISTA, EL TÍTULO DEL ARTÍCULO,
              EL DEL VOLUMEN, LA PRIMERA PÁGINA, EL AÑO… UN SOLO
              LUGAR PARA ESA CORRESPONDENCIA (TARJETA DEL 17/12/2026).
  USO       : SE INCLUYE CON xsl:include. LO INCLUYEN
              libro-a-crossref.xsl (<citation>) Y libro-a-thoth.xsl
              (references). CADA HOJA ESCRIBE LOS CAMPOS A SU MODO Y
              APLICA LAS REGLAS DE SU DESTINO: Crossref ADMITE UNA
              EDICIÓN DE HASTA 15 CARACTERES; Thoth PIDE UN ENTERO, UN
              ISBN-13 VÁLIDO, EL ISSN CON GUION Y FECHAS COMPLETAS, Y
              RECHAZA LA REFERENCIA ENTERA SI UN CAMPO NO CUMPLE (LOS
              CHECK DE SU TABLA reference, v1.19.0).
  LO QUE NO HACE: NO VALIDA NI DESCARTA: DEVUELVE LOS VALORES COMO
              ESTÁN EN EL CANÓNICO, SIN ESPACIOS DE MÁS. EL DOI TAMPOCO
              ESTÁ ACÁ: CADA HOJA YA LO LIMPIA Y LO CONTROLA A SU MODO.
  CLAVES DEL MAPA (SOLO LAS QUE TIENEN VALOR):
    autor            EL APELLIDO DEL PRIMER AUTOR (O SU NOMBRE SI ES
                     CORPORATIVO), O DEL PRIMER EDITOR SI NO HAY AUTOR
    articulo         'si' CUANDO pubwork="article" (UN ARTÍCULO DE REVISTA)
    revista          ARTÍCULO: EL TÍTULO DE LA REVISTA (citetitle)
    titulo-articulo  ARTÍCULO: SU TÍTULO; CAPÍTULO: EL DEL CAPÍTULO (title
                     CUANDO HAY citetitle)
    titulo-volumen   LIBRO, CAPÍTULO Y LO DEMÁS: EL DEL VOLUMEN (citetitle,
                     O title SI NO HAY citetitle)
    volumen numero   ARTÍCULO: volumenum E issuenum
    issn             ARTÍCULO: EL DE LA REVISTA
    edicion isbn     LIBRO, CAPÍTULO Y LO DEMÁS
    serie            LA COLECCIÓN (bibliomisc role="series")
    primera-pagina   LA PRIMERA DEL RANGO DE artpagenums
    anio             EL AÑO DE pubdate (CUATRO CIFRAS)
    fecha            pubdate SI TIENE LA FORMA AAAA, AAAA-MM O AAAA-MM-DD
    url              EL ENLACE DE bibliosource
    fecha-consulta   urldate (bibliomisc role="urldate")
  LAS REGLAS DE autor, DE LOS TÍTULOS, DE LA PÁGINA Y DEL AÑO SON LAS
  QUE TENÍA LA PLANTILLA «cita» DE libro-a-crossref.xsl: EL XML DE
  CROSSREF NO CAMBIA POR LA MUDANZA (PROBADO CON l-THOTH).
  ============================================================
-->
<xsl:stylesheet version="3.0"
  xmlns:xsl="http://www.w3.org/1999/XSL/Transform"
  xmlns:xs="http://www.w3.org/2001/XMLSchema"
  xmlns:xlink="http://www.w3.org/1999/xlink"
  xmlns:map="http://www.w3.org/2005/xpath-functions/map"
  xmlns:db="http://docbook.org/ns/docbook"
  xmlns:gbre="urn:gbpublisher:referencia"
  exclude-result-prefixes="xs xlink map db gbre">

  <!-- ==========================================================
       gbre:texto: EL TEXTO PLANO DE UN ELEMENTO CON MARCADO (UNA
       BASTARDILLA DENTRO DEL TÍTULO), SIN ESPACIOS DE MÁS
       ========================================================== -->
  <xsl:function name="gbre:texto" as="xs:string">
    <xsl:param name="nodos" as="node()*"/>
    <xsl:sequence select="normalize-space(string-join($nodos//text(), ''))"/>
  </xsl:function>

  <!-- ==========================================================
       gbre:campos: LOS CAMPOS DE UNA ENTRADA, COMO MAPA. UNA CLAVE
       SIN VALOR NO ESTÁ EN EL MAPA: QUIEN LO LEE PREGUNTA CON
       map:contains O TOMA EL VALOR VACÍO
       ========================================================== -->
  <xsl:function name="gbre:campos" as="map(xs:string, xs:string)">
    <xsl:param name="e" as="element()"/>
    <xsl:variable name="articulo" select="string($e/@pubwork) = 'article'"/>
    <xsl:variable name="paginas" select="normalize-space($e/db:artpagenums[1])"/>
    <xsl:variable name="pubdate" select="normalize-space($e/db:pubdate[1])"/>
    <xsl:variable name="anio" select="replace($pubdate, '^.*?([0-9]{4}).*$', '$1')"/>
    <xsl:variable name="pares" as="map(xs:string, xs:string)*">
      <!-- EL PRIMER AUTOR: PERSONA, CORPORATIVO O, SIN AUTOR, EL PRIMER EDITOR -->
      <xsl:sequence select="map {'autor': gbre:texto(($e/db:author/db:personname/db:surname, $e/db:author/db:orgname,
          $e/db:editor/db:personname/db:surname)[1])}"/>
      <xsl:choose>
        <xsl:when test="$articulo">
          <xsl:sequence select="map {'articulo': 'si'}"/>
          <xsl:sequence select="map {'revista': gbre:texto($e/db:citetitle[normalize-space()][1])}"/>
          <xsl:sequence select="map {'titulo-articulo': gbre:texto($e/db:title[normalize-space()][1])}"/>
          <xsl:sequence select="map {'volumen': normalize-space($e/db:volumenum[normalize-space()][1])}"/>
          <xsl:sequence select="map {'numero': normalize-space($e/db:issuenum[normalize-space()][1])}"/>
          <xsl:sequence select="map {'issn': normalize-space($e/db:biblioid[@class = 'issn'][normalize-space()][1])}"/>
        </xsl:when>
        <xsl:otherwise>
          <!-- LIBRO, CAPÍTULO Y LO DEMÁS: EL TÍTULO DEL VOLUMEN ES citetitle
               (O EL TÍTULO, EN UN LIBRO SIN citetitle); EL DEL CAPÍTULO,
               EL TÍTULO CUANDO HAY citetitle -->
          <xsl:sequence select="map {'titulo-volumen': gbre:texto(($e/db:citetitle, $e/db:title[not(../db:citetitle)])[normalize-space()][1])}"/>
          <xsl:if test="$e/db:citetitle">
            <xsl:sequence select="map {'titulo-articulo': gbre:texto($e/db:title[normalize-space()][1])}"/>
          </xsl:if>
          <xsl:sequence select="map {'edicion': normalize-space($e/db:edition[normalize-space()][1])}"/>
          <xsl:sequence select="map {'isbn': normalize-space($e/db:biblioid[@class = 'isbn'][normalize-space()][1])}"/>
        </xsl:otherwise>
      </xsl:choose>
      <xsl:sequence select="map {'serie': gbre:texto($e/db:bibliomisc[@role = 'series'][normalize-space()][1])}"/>
      <xsl:if test="$paginas != ''">
        <xsl:sequence select="map {'primera-pagina': normalize-space(tokenize($paginas, '[-–]')[1])}"/>
      </xsl:if>
      <xsl:if test="matches($anio, '^[0-9]{4}$')">
        <xsl:sequence select="map {'anio': $anio}"/>
      </xsl:if>
      <xsl:if test="matches($pubdate, '^[0-9]{4}(-[0-9]{2}(-[0-9]{2})?)?$')">
        <xsl:sequence select="map {'fecha': $pubdate}"/>
      </xsl:if>
      <xsl:sequence select="map {'url': normalize-space(($e/db:bibliosource/db:link/@xlink:href)[1])}"/>
      <xsl:sequence select="map {'fecha-consulta': normalize-space($e/db:bibliomisc[@role = 'urldate'][1])}"/>
    </xsl:variable>
    <!-- LO VACÍO NO ENTRA: UNA CLAVE PRESENTE SIEMPRE TIENE VALOR -->
    <xsl:sequence select="map:merge($pares[map:for-each(., function($k, $v) { $v != '' })])"/>
  </xsl:function>

</xsl:stylesheet>
