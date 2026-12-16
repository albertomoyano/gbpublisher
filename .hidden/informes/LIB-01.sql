-- codigo: LIB-01
-- grupo: Libro
-- nombre: Ficha del libro sin editorial o sin ISBN
-- alcance: libro
-- descripcion: Controla dos datos de la ficha del libro en curso: que tenga al
-- descripcion: menos una editorial y al menos un ISBN (el del impreso, el del EPUB o el propio del PDF).
-- descripcion: La editorial principal deposita en Crossref y da el lugar de
-- descripcion: edición. Sin resultados quiere decir que los dos están cargados.
-- descripcion: Se corrige en los metadatos del libro.
SELECT
    l.titulo_libro AS 'Libro',
    IF(EXISTS (SELECT 1 FROM libro_editorial le WHERE le.id_libro = l.id_libro),
       'cargada', 'FALTA') AS 'Editorial',
    IF((l.isbn_impreso IS NULL OR TRIM(l.isbn_impreso) = '')
       AND (l.isbn_epub IS NULL OR TRIM(l.isbn_epub) = '')
       AND (l.isbn_pdf IS NULL OR TRIM(l.isbn_pdf) = ''),
       'FALTA',
       CONCAT_WS(' / ', NULLIF(TRIM(l.isbn_impreso), ''), NULLIF(TRIM(l.isbn_epub), ''), NULLIF(TRIM(l.isbn_pdf), ''))) AS 'ISBN'
FROM (SELECT &1 AS id) prm
JOIN libros_md l ON l.id_proyecto = prm.id
WHERE NOT EXISTS (SELECT 1 FROM libro_editorial le WHERE le.id_libro = l.id_libro)
    OR ((l.isbn_impreso IS NULL OR TRIM(l.isbn_impreso) = '')
        AND (l.isbn_epub IS NULL OR TRIM(l.isbn_epub) = '')
        AND (l.isbn_pdf IS NULL OR TRIM(l.isbn_pdf) = ''))
