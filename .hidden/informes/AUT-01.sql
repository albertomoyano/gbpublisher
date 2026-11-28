-- codigo: AUT-01
-- grupo: Autores
-- nombre: Autores sin ORCID
-- alcance: base
-- descripcion: Personas de la base de autores que no tienen ORCID cargado.
-- descripcion: Crossref, SciELO y DOAJ lo piden para cada autor. La columna
-- descripcion: Participaciones cuenta en cuántos libros, capítulos y artículos
-- descripcion: figura cada persona: conviene empezar por las de arriba.
-- descripcion: Se corrige en la ficha del autor.
SELECT
    CONCAT(a.apellidos, ', ', a.nombre) AS 'Autor',
    a.afiliacion_actual AS 'Afiliación',
    (SELECT COUNT(*) FROM libro_autor la WHERE la.id_autor = a.id_autor)
      + (SELECT COUNT(*) FROM capitulo_autor ca WHERE ca.id_autor = a.id_autor)
      + (SELECT COUNT(*) FROM articulo_contribuyente ac WHERE ac.id_autor = a.id_autor) AS 'Participaciones'
FROM autores a
WHERE a.orcid IS NULL OR TRIM(a.orcid) = ''
ORDER BY 3 DESC, a.apellidos, a.nombre
