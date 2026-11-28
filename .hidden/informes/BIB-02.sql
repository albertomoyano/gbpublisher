-- codigo: BIB-02
-- grupo: Bibliografía
-- nombre: Referencias del proyecto sin año
-- alcance: proyecto
-- descripcion: Referencias del proyecto en curso que no tienen fecha (date) ni
-- descripcion: año (year). En los estilos autor-año la cita sale sin fecha. Se
-- descripcion: corrige en la pestaña de referencias, buscando por la clave.
SELECT
    b.clave_bibtex AS 'Clave',
    b.tipo_de_entrada AS 'Tipo',
    fa.valor AS 'Autor',
    ft.valor AS 'Título'
FROM (SELECT &1 AS id) prm
JOIN bibtex b ON b.id_proyecto = prm.id
LEFT JOIN bibtex_campo fa ON fa.id_bibtex = b.id AND fa.campo = 'author'
LEFT JOIN bibtex_campo ft ON ft.id_bibtex = b.id AND ft.campo = 'title'
WHERE NOT EXISTS (SELECT 1 FROM bibtex_campo x
                  WHERE x.id_bibtex = b.id AND x.campo IN ('date', 'year'))
ORDER BY b.clave_bibtex
