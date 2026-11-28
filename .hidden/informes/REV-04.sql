-- codigo: REV-04
-- grupo: Revista
-- nombre: Artículos sin páginas ni número electrónico
-- alcance: revista
-- descripcion: Artículos del número en curso que no tienen ni las páginas de
-- descripcion: inicio y fin ni el número electrónico (eXXX) de la publicación
-- descripcion: continua. Uno de los dos hace falta para citar el artículo y
-- descripcion: para el depósito en Crossref. Se corrige en los metadatos del
-- descripcion: artículo.
SELECT
    a.nombre_archivo AS 'Archivo',
    a.titulo AS 'Título',
    a.pagina_inicio AS 'Página inicial',
    a.pagina_fin AS 'Página final'
FROM (SELECT &1 AS id) prm
JOIN numero n ON n.id_proyecto = prm.id
JOIN articulo a ON a.id_numero = n.id_numero
WHERE (a.pagina_inicio IS NULL OR TRIM(a.pagina_inicio) = ''
       OR a.pagina_fin IS NULL OR TRIM(a.pagina_fin) = '')
    AND (a.elocation_id IS NULL OR TRIM(a.elocation_id) = '')
ORDER BY a.nombre_archivo
