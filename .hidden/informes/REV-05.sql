-- codigo: REV-05
-- grupo: Revista
-- nombre: Autores del número sin ORCID
-- alcance: revista
-- descripcion: Autores de los artículos del número en curso que no tienen
-- descripcion: ORCID. No incluye autores colectivos (grupos o instituciones),
-- descripcion: que no lo llevan. Se corrige en la ficha del autor.
SELECT
    a.nombre_archivo AS 'Archivo',
    CONCAT(au.apellidos, ', ', au.nombre) AS 'Autor',
    ac.orden AS 'Orden'
FROM (SELECT &1 AS id) prm
JOIN numero n ON n.id_proyecto = prm.id
JOIN articulo a ON a.id_numero = n.id_numero
JOIN articulo_contribuyente ac ON ac.id_articulo = a.id_articulo AND ac.rol = 'autor'
JOIN autores au ON au.id_autor = ac.id_autor
WHERE au.orcid IS NULL OR TRIM(au.orcid) = ''
ORDER BY a.nombre_archivo, ac.orden
