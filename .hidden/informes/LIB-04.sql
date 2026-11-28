-- codigo: LIB-04
-- grupo: Libro
-- nombre: Autores del libro sin afiliación
-- alcance: libro
-- descripcion: Personas que figuran en el libro en curso sin la afiliación que
-- descripcion: tenían al publicarse. Es la que sale impresa y la que va a los
-- descripcion: metadatos: no cambia aunque la persona después cambie de
-- descripcion: institución. Se corrige en los autores del libro o del capítulo.
SELECT
    x.donde AS 'Dónde',
    CONCAT(a.apellidos, ', ', a.nombre) AS 'Autor',
    x.rol AS 'Rol'
FROM (SELECT &1 AS id) prm
JOIN (
    SELECT l.id_proyecto, 0 AS grupo, CAST('libro' AS CHAR(300)) AS donde,
           la.id_autor, CAST(la.rol_libro AS CHAR(40)) AS rol, la.afiliacion_momento AS afiliacion
    FROM libro_autor la
    JOIN libros_md l ON l.id_libro = la.id_libro
    UNION ALL
    SELECT c.id_proyecto, 1, CAST(c.nombre_archivo AS CHAR(300)),
           ca.id_autor, CAST(ca.rol_autor AS CHAR(40)), ca.afiliacion_momento
    FROM capitulo_autor ca
    JOIN capitulos c ON c.id_capitulo = ca.id_capitulo
) x ON x.id_proyecto = prm.id
JOIN autores a ON a.id_autor = x.id_autor
WHERE x.afiliacion IS NULL OR TRIM(x.afiliacion) = ''
ORDER BY x.grupo, x.donde, a.apellidos, a.nombre
