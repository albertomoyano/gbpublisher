-- codigo: BIB-07
-- grupo: Bibliografía
-- nombre: Autores más citados
-- alcance: base
-- descripcion: Los 20 valores del campo autor (author) más citados en todos los
-- descripcion: proyectos de la base, con los años de las obras. El campo puede
-- descripcion: tener varios autores juntos: cuenta la combinación tal como está
-- descripcion: escrita. Un mismo autor escrito de dos maneras aparece dos veces.
SELECT
    fa.valor AS 'Autor',
    COUNT(*) AS 'Citas',
    COUNT(DISTINCT b.id_proyecto) AS 'Proyectos',
    GROUP_CONCAT(DISTINCT COALESCE(SUBSTRING(fd.valor, 1, 4), fy.valor)
                 ORDER BY COALESCE(SUBSTRING(fd.valor, 1, 4), fy.valor) DESC
                 SEPARATOR ', ') AS 'Años'
FROM bibtex b
JOIN bibtex_campo fa ON fa.id_bibtex = b.id AND fa.campo = 'author'
LEFT JOIN bibtex_campo fd ON fd.id_bibtex = b.id AND fd.campo = 'date'
LEFT JOIN bibtex_campo fy ON fy.id_bibtex = b.id AND fy.campo = 'year'
GROUP BY fa.valor
ORDER BY COUNT(*) DESC, fa.valor
LIMIT 20
