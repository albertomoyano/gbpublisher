-- codigo: REV-02
-- grupo: Revista
-- nombre: Artículos sin DOI
-- alcance: revista
-- descripcion: Artículos del número en curso que no tienen DOI. Sin DOI, el
-- descripcion: artículo no entra en el depósito de Crossref. Se corrige en los
-- descripcion: metadatos del artículo.
SELECT
    a.nombre_archivo AS 'Archivo',
    a.titulo AS 'Título',
    a.estado AS 'Estado'
FROM (SELECT &1 AS id) prm
JOIN numero n ON n.id_proyecto = prm.id
JOIN articulo a ON a.id_numero = n.id_numero
WHERE a.doi IS NULL OR TRIM(a.doi) = ''
ORDER BY a.nombre_archivo
