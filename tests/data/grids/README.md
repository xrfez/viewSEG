# Test grid

`us_noaa_conus.tif`: the NADCON grid NAD27 (EPSG:4267) to NAD83 (EPSG:4269) for
the conterminous United States, as PROJ distributes it, from
<https://cdn.proj.org/us_noaa_conus.tif> (172 kB, SHA-256
44611d823c48e5347500ee6afe40ff33d2b88cf817bf59f705ed4a4c3bd687d7).

Its own metadata states: "NAD27 (EPSG:4267) to NAD83 (EPSG:4269). Converted from
conus" and "Derived from work by NOAA. Public Domain".

The tests use it to check that a transformer uses the grid when it is present
and reports it as missing when it is not. It is not part of the library.
