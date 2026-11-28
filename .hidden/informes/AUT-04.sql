-- codigo: AUT-04
-- grupo: Autores
-- nombre: Posibles autores duplicados
-- alcance: base
-- descripcion: Fichas de autor con el mismo nombre y apellido. La comparación
-- descripcion: no distingue mayúsculas ni tildes. Dos personas pueden llamarse
-- descripcion: igual: revise cada caso antes de unificar. La columna Fichas da
-- descripcion: el número de cada ficha. El ORCID no se repite: la base no lo
-- descripcion: permite.
SELECT
    MIN(CONCAT(a.apellidos, ', ', a.nombre)) AS 'Autor',
    COUNT(*) AS 'Fichas repetidas',
    GROUP_CONCAT(a.id_autor ORDER BY a.id_autor SEPARATOR ', ') AS 'Fichas',
    GROUP_CONCAT(COALESCE(NULLIF(TRIM(a.orcid), ''), 'sin ORCID') ORDER BY a.id_autor SEPARATOR ' / ') AS 'ORCID'
FROM autores a
GROUP BY TRIM(a.apellidos), TRIM(a.nombre)
HAVING COUNT(*) > 1
ORDER BY 1
