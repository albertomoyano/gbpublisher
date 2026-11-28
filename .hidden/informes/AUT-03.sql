-- codigo: AUT-03
-- grupo: Autores
-- nombre: Autores con datos básicos incompletos
-- alcance: base
-- descripcion: Autores a los que les falta el correo, la afiliación o el país.
-- descripcion: La columna Falta dice cuáles. Son los datos que usan las salidas
-- descripcion: (la nota de autor, los metadatos de los indexadores). Se corrige
-- descripcion: en la ficha del autor.
SELECT
    CONCAT(a.apellidos, ', ', a.nombre) AS 'Autor',
    CONCAT_WS(', ',
        IF(a.email_principal IS NULL OR TRIM(a.email_principal) = '', 'correo', NULL),
        IF(a.afiliacion_actual IS NULL OR TRIM(a.afiliacion_actual) = '', 'afiliación', NULL),
        IF((a.pais_afiliacion IS NULL OR TRIM(a.pais_afiliacion) = '')
           AND (a.pais_afiliacion_codigo IS NULL OR TRIM(a.pais_afiliacion_codigo) = ''), 'país', NULL)
    ) AS 'Falta'
FROM autores a
WHERE a.email_principal IS NULL OR TRIM(a.email_principal) = ''
    OR a.afiliacion_actual IS NULL OR TRIM(a.afiliacion_actual) = ''
    OR ((a.pais_afiliacion IS NULL OR TRIM(a.pais_afiliacion) = '')
        AND (a.pais_afiliacion_codigo IS NULL OR TRIM(a.pais_afiliacion_codigo) = ''))
ORDER BY a.apellidos, a.nombre
