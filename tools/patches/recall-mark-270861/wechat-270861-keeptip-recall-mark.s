// WeChat 4.2.2 / build 270861 / arm64 only.
// keeptip with the recall tip placed right below the message that was recalled.
//
// Unlike wechat-270627-keeptip-self-recall.s this does NOT zero newmsgid in
// parseRevokeXML (0x48c1f20 goes back to its original eor). The real server id
// reaches CoReplaceOriginMessageByRevoke (0x32295ac), which looks the original
// message up. Three hooks there decide what happens to it:
//
//   0x322a240  original found      : ldr x8,[sp,#0x128]  -> b HookFound
//   0x322a5d8  original not found  : mov w0,#3           -> b HookMissing
//   0x3229d8c  original is a "pat" : b.ne 0x3229ee4      -> b HookPat
//
// plus one NOP in the chat view, 0x9bcba8 (see notes.md).
//
// Frame facts inside 0x32295ac (from the pristine dylib):
//   [sp,#0x2f0]  SystemExtInfo*     +0x1c8 newmsgid, +0x1d0 replacemsg (std::string)
//   sp+0x40      original Message   +0xdc local_id +0xe0 server_id +0xe8 sort_seq
//                                   +0xfc create_time +0x110 origin_source
//   sp+0x618     new tip Message    same layout (server_id = sp+0x6f8)
//   x21          incoming AddMsg Message, same layout; 0x322a770 copies
//                create_time/sort_seq/origin_source from x21 into the tip, sets
//                local_id = 0 and inserts it. Nothing after that reads x21.
//
// Loaded at 0x5c06620. Branch targets outside are absolute symbols set by build.py.

.text
.p2align 2
.globl _payload
_payload:
HookFound:
    bl      IsSelf
    cbnz    w0, 1f
    str     xzr, [sp, #0x6f8]       // tip.server_id = 0 (same as today's keeptip)
    add     x21, sp, #0x40          // take the position from the original message
    b       T_INSERT                // 0x322a770: insert tip, never touch the original
1:  ldr     x8, [sp, #0x128]        // own recall: replayed instruction, stock path
    b       T_FOUND_NEXT            // 0x322a244

HookMissing:
    bl      IsSelf
    cbnz    w0, 1f
    ldr     x8, [sp, #0x2f0]        // not in the database: behave exactly like today's
    str     xzr, [x8, #0x1c8]       // keeptip (id 0), so a late original is not dropped
    str     xzr, [sp, #0x6f8]
1:  mov     w0, #3                  // replayed instruction
    b       T_MISSING_NEXT          // 0x322a5dc

HookPat:
    b.ne    1f                      // not a pat: replayed branch
    bl      IsSelf
    cbnz    w0, 2f
1:  b       T_NORMAL                // 0x3229ee4
2:  b       T_PAT_DELETE            // 0x3229d90: own recall of a pat, stock path

// w0 = 1 when replacemsg contains a self-recall marker. Clobbers x8-x13, flags.
// Markers: U+4F60 + (che hui | shou hui | hui shou), "You recalled".
IsSelf:
    ldr     x8, [sp, #0x2f0]
    add     x8, x8, #0x1d0
    ldrsb   x9, [x8, #0x17]
    tbz     x9, #63, 1f
    ldp     x8, x9, [x8]
1:  add     x9, x8, x9              // x8 = cursor, x9 = end
    mov     w0, #0
2:  sub     x10, x9, x8
    cmp     x10, #9
    b.lo    9f
    ldr     x11, [x8]
    ldrb    w12, [x8, #8]
    movz    x13, #0xbde4            // e4 bd a0 e6 92 a4 e5 9b | 9e
    movk    x13, #0xe6a0, lsl #16
    movk    x13, #0xa492, lsl #32
    movk    x13, #0x9be5, lsl #48
    cmp     x11, x13
    b.eq    3f
    movk    x13, #0xb694, lsl #32   // e4 bd a0 e6 94 b6 e5 9b | 9e
    cmp     x11, x13
    b.ne    4f
3:  cmp     w12, #0x9e
    b.eq    8f
4:  movk    x13, #0xe5a0, lsl #16   // e4 bd a0 e5 9b 9e e6 94 | b6
    movk    x13, #0x9e9b, lsl #32
    movk    x13, #0x94e6, lsl #48
    cmp     x11, x13
    b.ne    5f
    cmp     w12, #0xb6
    b.eq    8f
5:  cmp     x10, #12
    b.lo    7f
    movz    x13, #0x6f59            // "You reca" | "lled"
    movk    x13, #0x2075, lsl #16
    movk    x13, #0x6572, lsl #32
    movk    x13, #0x6163, lsl #48
    cmp     x11, x13
    b.ne    7f
    ldr     w12, [x8, #8]
    movz    w13, #0x6c6c
    movk    w13, #0x6465, lsl #16
    cmp     w12, w13
    b.eq    8f
7:  add     x8, x8, #1
    b       2b
8:  mov     w0, #1
9:  ret
