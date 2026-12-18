# BodyParts3D asset licensing — FT-003

Source: BodyParts3D / Anatomography, The Database Center for Life Science (DBCLS),
https://lifesciencedb.jp/bp3d/. Downloaded via the mirror at
https://github.com/Kevin-Mattheus-Moerman/BodyParts3D (version 3.0 / 20110915, distributed
there as binary STL converted from the original OBJ).

**Licence: Creative Commons Attribution-Share Alike 2.1 Japan.**
http://dbarchive.biosciencedbc.jp/en/bodyparts3d/lic.html

Required attribution, shown in each app's More/About screen:

    BodyParts3D, © The Database Center for Life Science, licensed under
    CC Attribution-Share Alike 2.1 Japan.

Share-alike reaches the adapted model shipped as `body.glb` — a merged, decimated derivative
of the source meshes — and not this repository's own source code. If either app is ever
distributed publicly, confirm the attribution placement and that bundling the mesh is
distribution we are content with.

Please also cite the paper the data comes from:

    Mitsuhashi N, Fujieda K, Tamura T, Kawamoto S, Takagi T, Okubo K. BodyParts3D: 3D
    structure database for anatomical concepts. Nucleic Acids Res. 2009 Jan;37(Database
    issue):D782-5. https://doi.org/10.1093/nar/gkn613

Data archive DOI: http://doi.org/10.18908/lsdba.nbdc00837-000

## What is committed

Raw part STLs are **not** committed — the 114 parts this map references are about 405 MB in
total. Only the built `body.glb` derivative is, at roughly 2.3 MB. Re-fetch the raw parts with
`tools/bodymesh_fetch.py` before running `python -m fitness_trainer.bodymesh.build`.
