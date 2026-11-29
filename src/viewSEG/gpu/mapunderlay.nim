## The map's pictures under the points: pieces of georeferenced pictures drawn as textured
## triangles with OpenGL 3.3, under every other map layer (`gpu/mappoints` calls `draw`).
##
## What it holds. One RGBA8 texture (premultiplied alpha) for each piece resident, named by
## the picture's id and the piece's `PieceKey`, with the piece's vertices in a buffer of its
## own, and one preview texture per picture. It takes bytes and vertices from its caller
## (`setPiece`, `setPreview`), and frees what the caller names (`dropPiece`, `dropPreview`,
## `removePicture`, `free`). It never decides what to keep: the caller works that out
## (`core/underlaytiles.chooseDrops`) from the bytes this module reports (`textureBytes`,
## `pieceBytes`). Textures hold no mipmaps: they are sampled linearly (`GL_LINEAR`, no
## mipmap levels) and clamped to the edge texel, so a piece's border never reads past it.
##
## Vertices. A piece's `PieceMesh` gives a grid of points in map coordinates (float64). They
## go to the GPU relative to an `origin` the caller names, converted to float32 after the
## subtraction in float64, as `gpu/mappoints` does; each frame the origin less the view's
## centre is one uniform. So a map at coordinates of millions keeps its precision. Pass the
## SAME origin for every piece of one picture (a corner of it, say): then two neighbouring
## pieces compute their shared edge from the same numbers and meet exactly, and the
## rasteriser leaves neither a gap nor a doubled pixel between them. The rule when the
## origin changes (the placement or the map's system did): give EVERY resident piece and the
## preview its mesh again with the new origin (`setMesh`, `setPreviewMesh`) before the next
## frame, and new pieces the new origin. Pieces left on the old origin are still drawn in
## the right place (each carries its own), but they meet pieces of the new origin with
## float32 rounding differences, which can leave hairline cracks or doubled pixels.
## The preview's texture is read no further than the centre of the last texel the picture
## reaches, so a texel past the picture's extent never contributes to a drawn pixel. Each grid cell is two
## triangles, split along the diagonal from point (i, j) to point (i + 1, j + 1), as
## `PieceMesh` says. A grid has at most 65 536 points (the core gives at most 129 x 129).
## The vertex buffers are built when a piece or a mesh is given and kept; a frame uploads
## nothing. When the placement or the map's system changes, the caller gives each resident
## piece (and the preview) its new mesh with `setMesh` (`setPreviewMesh`); the textures stay.
##
## Drawing. Per picture, in the order of the frame's list (bottom first), shown and with an
## opacity above 0: the preview first (when asked), then the pieces the frame names, the
## coarsest level first and the finest last, so a stand-in piece of a coarser level lies
## under the finer pieces over it and never beside them. Blending is premultiplied
## (`GL_ONE`, `GL_ONE_MINUS_SRC_ALPHA`) with every channel times the opacity. A piece or
## preview not resident is skipped (the pieces beneath show).
##
## Everything runs on the UI thread with the frontend's GL context current. Objects are
## freed explicitly (`free`), never by a destructor. The GL state a call changes (program,
## vertex array, texture and unit, blend function, pixel unpacking) is restored.

import std/tables
import ../core/[mapview, spatial, underlaytiles]
import gl, textures

const
  MaxTextureSide* = 2048
    ## the largest texture taken: a piece is at most 512 on a side, a preview 2048
  MaxMeshPoints* = 65536
    ## the most points a mesh may have (its indices are 16 bits)

type
  UnderlayUniform = enum
    uuOffset = "offset", uuScale = "scale", uuUv = "uvScale", uuOpacity = "opacity",
        uuUvMax = "uvMax",
    uuTexture = "tex"

  UnderlayDraw* = object
    ## One picture of a frame.
    id*: int          ## the caller's name for the picture
    shown*: bool
    opacity*: float32 ## 0 to 1; a picture of no opacity (or NaN) draws nothing
    preview*: bool    ## draw the picture's preview under its pieces
    pieces*: seq[PieceKey]
      ## the pieces to draw, in any order: drawn coarsest level (largest `level`) first

  GpuPiece = object
    picture: int
    key: PieceKey     ## unused for a preview
    tex, vao, vbo, ebo: GLuint
    width, height: int
    indices: int
    origin: MapPoint
    uvX, uvY: float32 ## the share of the texture the picture's edges reach (1 for a piece)
    maxU, maxV: float32
      ## the last texture position drawn: the centre of the last texel the picture reaches
      ## (1 for a piece), so no texel past the picture's edge is read by linear filtering

  PieceId = tuple[picture, level, col, row: int]

  UnderlayGpu* = object
    ## The program and the resident textures.
    program: GLuint
    loc: array[UnderlayUniform, GLint]
    pieces: seq[GpuPiece]
    index: Table[PieceId, int] ## where each piece is in `pieces`
    previews: seq[GpuPiece]
    version: int
    drawn: int

const
  vertexShader = """
#version 330 core
layout(location = 0) in vec2 pos; // relative to the piece's origin
layout(location = 1) in vec2 texel;
uniform vec2 offset; // the origin less the view's centre, in map units
uniform vec2 scale;  // ndc per map unit
uniform vec2 uvScale;
out vec2 uv;
void main() {
  gl_Position = vec4((pos + offset) * scale, 0.0, 1.0);
  uv = texel * uvScale;
}
"""
  fragmentShader = """
#version 330 core
uniform sampler2D tex;
uniform float opacity;
uniform vec2 uvMax; // the last texture position that holds picture
in vec2 uv;
out vec4 colour;
void main() { colour = texture(tex, min(uv, uvMax)) * opacity; } // premultiplied
"""

proc initUnderlayGpu*(): (UnderlayGpu, string) =
  ## The program, with a GL context current: "" or why not.
  var g = UnderlayGpu()
  if glDrawElements.isNil:
    return (g, "OpenGL indexed drawing missing")
  let (program, err) = buildProgram(vertexShader, fragmentShader, "map pictures")
  if program == 0: return (g, err)
  g.program = program
  for u in UnderlayUniform:
    g.loc[u] = glGetUniformLocation(program, cstring($u))
  (g, "")

func version*(g: UnderlayGpu): int {.inline.} = g.version
  ## Counts every change to what is resident (a frame is drawn again when it moves).

func drawn*(g: UnderlayGpu): int {.inline.} = g.drawn
  ## The pieces and previews the last `draw` drew (for tests).

func textureBytes*(g: UnderlayGpu): int =
  ## The bytes of every texture resident, previews too: width x height x 4 each.
  for p in g.pieces: result += p.width * p.height * 4
  for p in g.previews: result += p.width * p.height * 4

func pieceBytes*(g: UnderlayGpu; picture: int; key: PieceKey): int =
  ## The bytes of that piece's texture; 0 when it is not resident.
  for p in g.pieces:
    if p.picture == picture and p.key == key: return p.width * p.height * 4

func previewBytes*(g: UnderlayGpu; picture: int): int =
  ## The bytes of the picture's preview texture; 0 for none.
  for p in g.previews:
    if p.picture == picture: return p.width * p.height * 4

func hasPiece*(g: UnderlayGpu; picture: int; key: PieceKey): bool =
  g.pieceBytes(picture, key) > 0

func pieceCount*(g: UnderlayGpu): int {.inline.} = g.pieces.len
  ## The pieces resident (previews not counted).

func idOf(picture: int; key: PieceKey): PieceId {.inline.} =
  (picture, key.level, key.col, key.row)

func pieceAt(g: UnderlayGpu; picture: int; key: PieceKey): int =
  g.index.getOrDefault(idOf(picture, key), -1)

func previewAt(g: UnderlayGpu; picture: int): int =
  result = -1
  for i, p in g.previews:
    if p.picture == picture: return i

func finite(x: float64): bool {.inline.} = x - x == 0.0

func meshFits(m: PieceMesh): bool =
  ## Whether `m` is a grid the drawer can take: sizes agree, at least a cell, every
  ## position and texture coordinate a finite number.
  result = m.cols >= 2 and m.rows >= 2 and m.cols * m.rows <= MaxMeshPoints and
    m.x.len == m.cols * m.rows and m.y.len == m.x.len and m.u.len == m.cols and
    m.v.len == m.rows
  if result:
    for i in 0 ..< m.x.len:
      if not (m.x[i].finite and m.y[i].finite): return false
    for u in m.u:
      if not float64(u).finite: return false
    for v in m.v:
      if not float64(v).finite: return false

type Saved = object
  vao, buffer, unpack, rowLength: GLint

proc saveBuffers(): Saved =
  glGetIntegerv(GL_VERTEX_ARRAY_BINDING, addr result.vao)
  glGetIntegerv(GL_ARRAY_BUFFER_BINDING, addr result.buffer)
  glGetIntegerv(GL_UNPACK_ALIGNMENT, addr result.unpack)
  glGetIntegerv(GL_UNPACK_ROW_LENGTH, addr result.rowLength)

proc restore(s: Saved) =
  glBindVertexArray(GLuint(s.vao))
  glBindBuffer(GL_ARRAY_BUFFER, GLuint(s.buffer))
  glPixelStorei(GL_UNPACK_ALIGNMENT, s.unpack)
  glPixelStorei(GL_UNPACK_ROW_LENGTH, s.rowLength)

proc buildGeometry(p: var GpuPiece; m: PieceMesh; origin: MapPoint) =
  ## Fills `p`'s vertex array with the grid `m`, relative to `origin`, and two triangles a
  ## cell along the diagonal from (i, j) to (i + 1, j + 1). The caller saved the bindings.
  var verts = newSeq[float32](m.cols * m.rows * 4)
  for j in 0 ..< m.rows:
    for i in 0 ..< m.cols:
      let k = j * m.cols + i
      verts[4 * k] = float32(m.x[k] - origin.x)
      verts[4 * k + 1] = float32(m.y[k] - origin.y)
      verts[4 * k + 2] = m.u[i]
      verts[4 * k + 3] = m.v[j]
  var idx = newSeqOfCap[uint16]((m.cols - 1) * (m.rows - 1) * 6)
  for j in 0 ..< m.rows - 1:
    for i in 0 ..< m.cols - 1:
      let a = uint16(j * m.cols + i)
      let b = a + 1 # right
      let c = a + uint16(m.cols) # below
      let d = c + 1 # the opposite corner
      for k in [a, b, d, a, d, c]: idx.add k
  if p.vao == 0:
    glGenVertexArrays(1, addr p.vao)
    glGenBuffers(1, addr p.vbo)
    glGenBuffers(1, addr p.ebo)
  glBindVertexArray(p.vao)
  glBindBuffer(GL_ARRAY_BUFFER, p.vbo)
  glBufferData(GL_ARRAY_BUFFER, GLsizeiptr(verts.len * 4), addr verts[0], GL_STATIC_DRAW)
  glEnableVertexAttribArray(0)
  glVertexAttribPointer(0, 2, GL_FLOAT, 0, 16, nil)
  glEnableVertexAttribArray(1)
  glVertexAttribPointer(1, 2, GL_FLOAT, 0, 16, cast[pointer](8))
  glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, p.ebo) # part of the vertex array's state
  glBufferData(GL_ELEMENT_ARRAY_BUFFER, GLsizeiptr(idx.len * 2), addr idx[0], GL_STATIC_DRAW)
  p.indices = idx.len
  p.origin = origin

proc uploadTexture(p: var GpuPiece; width, height: int; rgba: openArray[byte]) =
  var lastTex, lastUnit: GLint
  glGetIntegerv(GL_ACTIVE_TEXTURE, addr lastUnit)
  glActiveTexture(GL_TEXTURE0)
  glGetIntegerv(GL_TEXTURE_BINDING_2D, addr lastTex)
  if p.tex == 0:
    glGenTextures(1, addr p.tex)
  glBindTexture(GL_TEXTURE_2D, p.tex)
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GLint(GL_LINEAR))
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GLint(GL_LINEAR))
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GLint(GL_CLAMP_TO_EDGE))
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GLint(GL_CLAMP_TO_EDGE))
  glPixelStorei(GL_UNPACK_ALIGNMENT, 4)
  glPixelStorei(GL_UNPACK_ROW_LENGTH, 0)
  glTexImage2D(GL_TEXTURE_2D, 0, GLint(GL_RGBA8), GLsizei(width), GLsizei(height), 0, GL_RGBA,
    GL_UNSIGNED_BYTE, addr rgba[0])
  glBindTexture(GL_TEXTURE_2D, GLuint(lastTex))
  glActiveTexture(GLenum(lastUnit))
  (p.width, p.height) = (width, height)

proc freePiece(p: var GpuPiece) =
  if p.tex != 0: glDeleteTextures(1, addr p.tex)
  if p.vao != 0: glDeleteVertexArrays(1, addr p.vao)
  if p.vbo != 0: glDeleteBuffers(1, addr p.vbo)
  if p.ebo != 0: glDeleteBuffers(1, addr p.ebo)
  p = GpuPiece()

func texturesFit(width, height: int; rgba: openArray[byte]): bool =
  width > 0 and height > 0 and width <= MaxTextureSide and height <= MaxTextureSide and
    rgba.len == width * height * 4

proc store(list: var seq[GpuPiece]; at: int; picture: int; key: PieceKey; width, height: int;
    rgba: openArray[byte]; m: PieceMesh; origin: MapPoint; uvX, uvY, maxU, maxV: float32): bool =
  ## Makes or replaces the entry `at` (-1: a new one) of `list`.
  result = texturesFit(width, height, rgba) and m.meshFits and
    origin.x.finite and origin.y.finite
  if result:
    let saved = saveBuffers()
    var p = if at >= 0: move list[at] else: GpuPiece(picture: picture, key: key)
    (p.uvX, p.uvY) = (uvX, uvY)
    (p.maxU, p.maxV) = (maxU, maxV)
    p.uploadTexture(width, height, rgba)
    p.buildGeometry(m, origin)
    if at >= 0: list[at] = move p
    else: list.add move p
    saved.restore()

proc setPiece*(g: var UnderlayGpu; picture: int; key: PieceKey; width, height: int;
    rgba: openArray[byte]; mesh: PieceMesh; origin: MapPoint): bool =
  ## Makes the piece `key` of `picture` resident, or replaces it: `width` x `height` pixels
  ## (at most `MaxTextureSide`) of premultiplied RGBA8, rows from the top, and its vertices
  ## relative to `origin`. False, with nothing changed, when the sizes disagree, the mesh is
  ## not a grid of at least 2 x 2 finite points, or `origin` is not finite.
  let at = g.pieceAt(picture, key)
  result = g.pieces.store(at, picture, key, width, height, rgba, mesh, origin, 1, 1, 1, 1)
  if result:
    if at < 0: g.index[idOf(picture, key)] = g.pieces.high
    inc g.version

func lastCentre(size, source, covered: int): float32 =
  ## The texture position of the centre of the last of `size` texels that the picture
  ## (`source` of `covered` pixels, along the same axis) reaches: texels past it are never
  ## read, not even by the linear filter.
  float32((float64(max(1, (size * source + covered - 1) div covered)) - 0.5) / float64(size))

proc setPreview*(g: var UnderlayGpu; picture: int; width, height: int; rgba: openArray[byte];
    sourceWidth, sourceHeight, coveredWidth, coveredHeight: int; mesh: PieceMesh;
    origin: MapPoint): bool =
  ## Makes the picture's preview resident, or replaces it: `width` x `height` pixels, which
  ## cover `coveredWidth` x `coveredHeight` pixels of the level they were made from, of
  ## which `sourceWidth` x `sourceHeight` are the picture (`core/underlayjobs.
  ## UnderlayPreview`: the last box is partial). `mesh` is the whole picture as one grid,
  ## its u and v running 0 to 1 over the picture's edges; the preview's texture is mapped
  ## over the covered extent, so the picture's right edge is at `sourceWidth /
  ## coveredWidth` of the texture. False, with nothing changed, as for `setPiece`, or when a
  ## size is not positive or the source is larger than the covered extent.
  result = sourceWidth > 0 and sourceHeight > 0 and coveredWidth >= sourceWidth and
    coveredHeight >= sourceHeight and g.previews.store(g.previewAt(picture), picture,
    PieceKey(), width, height, rgba, mesh, origin, float32(sourceWidth / coveredWidth),
    float32(sourceHeight / coveredHeight), lastCentre(width, sourceWidth, coveredWidth),
    lastCentre(height, sourceHeight, coveredHeight))
  if result: inc g.version

proc rebuild(g: var GpuPiece; mesh: PieceMesh; origin: MapPoint): bool =
  result = mesh.meshFits and origin.x.finite and origin.y.finite
  if result:
    let saved = saveBuffers()
    g.buildGeometry(mesh, origin)
    saved.restore()

proc setMesh*(g: var UnderlayGpu; picture: int; key: PieceKey; mesh: PieceMesh;
    origin: MapPoint): bool =
  ## Gives a resident piece new vertices (the placement or the map's system changed); its
  ## texture stays. False when the piece is not resident or the mesh is refused (as for
  ## `setPiece`): the old vertices then stay.
  let i = g.pieceAt(picture, key)
  result = i >= 0 and g.pieces[i].rebuild(mesh, origin)
  if result: inc g.version

proc setPreviewMesh*(g: var UnderlayGpu; picture: int; mesh: PieceMesh;
    origin: MapPoint): bool =
  ## `setMesh` for the picture's preview.
  let i = g.previewAt(picture)
  result = i >= 0 and g.previews[i].rebuild(mesh, origin)
  if result: inc g.version

proc dropPiece*(g: var UnderlayGpu; picture: int; key: PieceKey) =
  ## Frees one piece's texture and vertices; nothing for one not resident.
  let i = g.pieceAt(picture, key)
  if i >= 0:
    g.pieces[i].freePiece()
    g.index.del idOf(picture, key)
    let last = g.pieces.high
    if i != last: # the last piece takes its place
      g.pieces[i] = move g.pieces[last]
      g.index[(g.pieces[i].picture, g.pieces[i].key.level, g.pieces[i].key.col,
        g.pieces[i].key.row)] = i
    g.pieces.setLen last
    inc g.version

proc dropPreview*(g: var UnderlayGpu; picture: int) =
  let i = g.previewAt(picture)
  if i >= 0:
    g.previews[i].freePiece()
    g.previews.delete i
    inc g.version

proc removePicture*(g: var UnderlayGpu; picture: int) =
  ## Frees everything of the picture: every piece and the preview.
  var kept: seq[GpuPiece]
  g.index.clear()
  for p in g.pieces.mitems:
    if p.picture == picture:
      p.freePiece()
    else:
      g.index[(p.picture, p.key.level, p.key.col, p.key.row)] = kept.len
      kept.add move p
  g.pieces = move kept
  g.dropPreview(picture)
  inc g.version

proc drawOne(g: UnderlayGpu; p: GpuPiece; opacity: float32) =
  glBindTexture(GL_TEXTURE_2D, p.tex)
  glBindVertexArray(p.vao)
  glUniform2f(g.loc[uuUv], p.uvX, p.uvY)
  glUniform2f(g.loc[uuUvMax], p.maxU, p.maxV)
  glUniform1f(g.loc[uuOpacity], opacity)
  glDrawElements(GL_TRIANGLES, GLsizei(p.indices), GL_UNSIGNED_SHORT, nil)

proc draw*(g: var UnderlayGpu; frames: openArray[UnderlayDraw]; area: Bounds) =
  ## Draws the pictures `frames` names into the framebuffer bound, for map area `area`, in
  ## the order given. Blending is on by the caller; its blend function, program, vertex
  ## array and texture are bound again.
  g.drawn = 0
  if g.program == 0 or not (area.width > 0) or not (area.height > 0) or frames.len == 0:
    return
  var lastProgram, lastVao, lastTex, lastUnit, lastSrc, lastDst: GLint
  glGetIntegerv(GL_CURRENT_PROGRAM, addr lastProgram)
  glGetIntegerv(GL_VERTEX_ARRAY_BINDING, addr lastVao)
  glGetIntegerv(GL_ACTIVE_TEXTURE, addr lastUnit)
  glGetIntegerv(GL_BLEND_SRC_RGB, addr lastSrc)
  glGetIntegerv(GL_BLEND_DST_RGB, addr lastDst)
  glActiveTexture(GL_TEXTURE0)
  glGetIntegerv(GL_TEXTURE_BINDING_2D, addr lastTex)
  glUseProgram(g.program)
  glBlendFunc(GL_ONE, GL_ONE_MINUS_SRC_ALPHA)
  glUniform1i(g.loc[uuTexture], 0)
  glUniform2f(g.loc[uuScale], float32(2 / area.width), float32(2 / area.height))
  let centre = (x: (area.minX + area.maxX) / 2, y: (area.minY + area.maxY) / 2)
  var lastOrigin = MapPoint()
  var haveOrigin = false
  template place(p: GpuPiece) =
    if not haveOrigin or p.origin != lastOrigin:
      haveOrigin = true
      glUniform2f(g.loc[uuOffset], float32(p.origin.x - centre.x),
        float32(p.origin.y - centre.y))
      lastOrigin = p.origin
  for d in frames:
    if d.shown and d.opacity > 0:
      let opacity = min(d.opacity, 1'f32)
      let pi = g.previewAt(d.id)
      if d.preview and pi >= 0:
        place(g.previews[pi])
        g.drawOne(g.previews[pi], opacity)
        inc g.drawn
      var level = int.high # the levels, the coarsest first: each pass takes the next finer
      while true:
        var next = -1
        for k in d.pieces:
          if k.level < level and k.level > next: next = k.level
        if next < 0: break
        for k in d.pieces:
          if k.level == next:
            let i = g.pieceAt(d.id, k)
            if i >= 0:
              place(g.pieces[i])
              g.drawOne(g.pieces[i], opacity)
              inc g.drawn
        level = next
  glBindTexture(GL_TEXTURE_2D, GLuint(lastTex))
  glActiveTexture(GLenum(lastUnit))
  glBindVertexArray(GLuint(lastVao))
  glUseProgram(GLuint(lastProgram))
  glBlendFunc(GLenum(lastSrc), GLenum(lastDst))

proc free*(g: var UnderlayGpu) =
  ## Deletes every GL object: textures, vertex buffers and the program.
  for p in g.pieces.mitems: p.freePiece()
  for p in g.previews.mitems: p.freePiece()
  if g.program != 0: glDeleteProgram(g.program)
  g = UnderlayGpu()
