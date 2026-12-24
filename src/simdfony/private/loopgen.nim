## Lower only validated expressions. Planning is bound in the client via
## chooseBody, chooseLoop and chooseVL; this module never tests host flags.
import ".." / blocks
import loopmaps, loopplan

proc emitExpr(t: var NifBuilder; x: LoopParts; pack, n: NifCursor; mode: VectorizationPlan) =
  case n.exprKind
  of AtX:
    if mode == arrayLoop:
      t.withTree CallX, n.info:
        t.bindSym "[]"
        t.addSubtree n.firstChild
        t.addSubtree x.index
    elif x.multi:
      t.withTree CallX, n.info:
        if mode == scalableLoop: t.bindSym "vlInput"
        else: t.bindSym "loopRead"
        t.addSubtree pack
        t.addSubtree n.firstChild
        t.addSubtree x.index
    else: t.addSubtree x.index
  of ParX: t.emitExpr x, pack, n.firstChild, mode
  of PrefixX, InfixX:
    t.withTree CallX, n.info:
      if mode == scalableLoop:
        case n.firstChild.identText
        of "+": t.bindSym "vlPlus"
        of "-":
          if n.exprKind == PrefixX: t.bindSym "vlNegate"
          else: t.bindSym "vlMinus"
        of "*": t.bindSym "vlTimes"
        else: t.bindSym "vlRatio"
        t.addSubtree pack # active lane count, not a type
      else:
        case n.firstChild.identText
        of "+": t.bindSym "+"
        of "-": t.bindSym "-"
        of "*": t.bindSym "*"
        else: t.bindSym "/"
      t.emitExpr x, pack, n.childAt(1), mode
      if n.exprKind == InfixX: t.emitExpr x, pack, n.childAt(2), mode
  else:
    if mode == arrayLoop: t.addSubtree n
    else:
      t.withTree CallX, n.info:
        if mode == scalableLoop: t.bindSym "vlFill"
        else: t.bindSym "splat"
        t.addSubtree pack
        t.addSubtree n

proc emitArrayLoop(t: var NifBuilder; x: LoopParts; pack: NifCursor; suffix = false) =
  # Copy only the index declaration. Re-emitting the original loop would
  # allow caller-defined len, range or arithmetic to change the semantics.
  let info = x.rhs.info
  t.withTree StmtsS, info:
    t.withTree ForS, info:
      t.withTree CallX, info:
        t.bindSym "laneIndices"
        if suffix:
          t.withTree CallX, info:
            t.bindSym "tailStart"
            t.addSubtree pack
            t.addSubtree x.span
        else: t.addIntLit 0
        t.withTree CallX, info:
          t.bindSym "len"
          t.addSubtree x.span
      t.addSubtree asForStmt(x.loop).vars
      t.withTree StmtsS, info:
        t.withTree CallS, info:
          t.bindSym "[]="
          t.addSubtree x.span
          t.addSubtree x.index
          t.emitExpr x, pack, x.rhs, arrayLoop

proc emitMap(t: var NifBuilder; x: LoopParts; pack: NifCursor) =
  t.withTree StmtsS, x.rhs.info:
    t.withTree CallS, x.rhs.info:
      if x.multi: t.bindSym "mapInputs"
      else: t.bindSym "simdMap"
      t.addSubtree pack
      t.addSubtree x.span
      t.addSubtree x.index
      t.emitExpr x, pack, x.rhs, fixedLoop

proc packLoop(x: LoopParts; pack: NifCursor; fits: bool): NifBuilder =
  result = createTree()
  result.withTree StmtsS, x.rhs.info:
    result.withTree CallS, x.rhs.info:
      result.bindSym "chooseBody"
      if fits: result.bindSym "true"
      else: result.bindSym "false"
      result.emitArrayLoop x, pack
      result.withTree WhenS, x.rhs.info:
        result.withTree ElifU, x.rhs.info:
          result.bindSym "scalarTail"
          result.withTree StmtsS, x.rhs.info:
            # Use explicit same-index loads even for a single span here:
            # public simdMap always processes a padded last pack.
            var indexed = x
            indexed.multi = true
            result.emitMap indexed, pack
            result.emitArrayLoop x, pack, true
        result.withTree ElseU, x.rhs.info:
          result.emitMap x, pack

proc emitVariable(t: var NifBuilder; kind: NimonyStmt; r: Routine;
                  sym: SymId; x: LoopParts; count: NifCursor) =
  # The same fresh name used for the fixed-width type is available here
  # for the number of active lanes. Neither ever leaves its specialization.
  let info = r.name.info
  t.withTree CallS, info:
    t.bindSym "vectorTarget"
    t.addSymUse sym, info
  t.withTree kind, info:
    t.addSymDef sym, info
    t.addEmptyNode3()
    t.addSubtree r.params
    t.addSubtree r.retType
    t.withTree PragmasU, info: t.addIdent "noinline"
    t.addEmptyNode()
    t.withTree StmtsS, info:
      t.withTree CallS, x.rhs.info:
        if x.multi: t.bindSym "mapVLInputs"
        else: t.bindSym "mapVL"
        t.addSubtree x.span
        t.addSubtree count
        t.addSubtree x.index
        t.emitExpr x, count, x.rhs, scalableLoop
