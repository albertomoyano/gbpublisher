-- codigo: BIB-03
-- grupo: Bibliografía
-- nombre: Referencias del proyecto sin autor ni editor
-- alcance: proyecto
-- descripcion: Referencias del proyecto en curso que no tienen autor (author)
-- descripcion: ni editor (editor). La cita sale encabezada por el título, que
-- descripcion: a veces es correcto (obras anónimas, normas) y a veces es un
-- descripcion: dato que falta. Se revisa en la pestaña de referencias.
SELECT
    b.clave_bibtex AS 'Clave',
    b.tipo_de_entrada AS 'Tipo',
    ft.valor AS 'Título',
    COALESCE(SUBSTRING(fd.valor, 1, 4), fy.valor) AS 'Año'
FROM (SELECT &1 AS id) prm
JOIN bibtex b ON b.id_proyecto = prm.id
LEFT JOIN bibtex_campo ft ON ft.id_bibtex = b.id AND ft.campo = 'title'
LEFT JOIN bibtex_campo fd ON fd.id_bibtex = b.id AND fd.campo = 'date'
LEFT JOIN bibtex_campo fy ON fy.id_bibtex = b.id AND fy.campo = 'year'
WHERE NOT EXISTS (SELECT 1 FROM bibtex_campo x
                  WHERE x.id_bibtex = b.id AND x.campo IN ('author', 'editor'))
ORDER BY b.clave_bibtex
