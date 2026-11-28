-- codigo: LIB-03
-- grupo: Libro
-- nombre: Autores del libro sin ORCID
-- alcance: libro
-- descripcion: Personas que figuran en el libro en curso (en la ficha del libro
-- descripcion: o en la de algún capítulo) y no tienen ORCID. La columna Dónde
-- descripcion: dice si están en el libro o en qué archivo. Se corrige en la
-- descripcion: ficha del autor.
SELECT
    x.donde AS 'Dónde',
    CONCAT(a.apellidos, ', ', a.nombre) AS 'Autor',
    x.rol AS 'Rol'
FROM (SELECT &1 AS id) prm
JOIN (
    SELECT l.id_proyecto, 0 AS grupo, CAST('libro' AS CHAR(300)) AS donde,
           la.id_autor, CAST(la.rol_libro AS CHAR(40)) AS rol
    FROM libro_autor la
    JOIN libros_md l ON l.id_libro = la.id_libro
    UNION ALL
    SELECT c.id_proyecto, 1, CAST(c.nombre_archivo AS CHAR(300)),
           ca.id_autor, CAST(ca.rol_autor AS CHAR(40))
    FROM capitulo_autor ca
    JOIN capitulos c ON c.id_capitulo = ca.id_capitulo
) x ON x.id_proyecto = prm.id
JOIN autores a ON a.id_autor = x.id_autor
WHERE a.orcid IS NULL OR TRIM(a.orcid) = ''
ORDER BY x.grupo, x.donde, a.apellidos, a.nombre
