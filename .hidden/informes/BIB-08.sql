-- codigo: BIB-08
-- grupo: Bibliografía
-- nombre: Lugares de edición más frecuentes
-- alcance: base
-- descripcion: Los 20 lugares de edición (location) más frecuentes en todos los
-- descripcion: proyectos de la base, con las editoriales de cada uno. Ayuda a
-- descripcion: ver variantes de una misma ciudad (Buenos Aires, Bs. As.,
-- descripcion: Ciudad Autónoma de Buenos Aires) que conviene unificar.
SELECT
    fl.valor AS 'Lugar',
    COUNT(*) AS 'Referencias',
    GROUP_CONCAT(DISTINCT fp.valor ORDER BY fp.valor SEPARATOR '; ') AS 'Editoriales'
FROM bibtex b
JOIN bibtex_campo fl ON fl.id_bibtex = b.id AND fl.campo = 'location'
LEFT JOIN bibtex_campo fp ON fp.id_bibtex = b.id AND fp.campo = 'publisher'
GROUP BY fl.valor
ORDER BY COUNT(*) DESC, fl.valor
LIMIT 20
