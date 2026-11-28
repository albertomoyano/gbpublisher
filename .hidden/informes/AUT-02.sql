-- codigo: AUT-02
-- grupo: Autores
-- nombre: Afiliaciones sin ROR
-- alcance: base
-- descripcion: Autores con afiliación actual cargada pero sin su identificador
-- descripcion: ROR. Sin ROR, los indexadores no pueden reconocer la institución
-- descripcion: y la tratan como un texto libre. Se corrige en la ficha del autor.
SELECT
    CONCAT(a.apellidos, ', ', a.nombre) AS 'Autor',
    a.afiliacion_actual AS 'Afiliación',
    a.pais_afiliacion AS 'País'
FROM autores a
WHERE a.afiliacion_actual IS NOT NULL
    AND TRIM(a.afiliacion_actual) <> ''
    AND (a.ror_afiliacion_actual IS NULL OR TRIM(a.ror_afiliacion_actual) = '')
ORDER BY a.afiliacion_actual, a.apellidos, a.nombre
