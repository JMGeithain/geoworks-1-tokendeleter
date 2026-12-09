; SPDX-License-Identifier: Apache-2.0
; Copyright 2026 Johannes Möller
; Token Deleter for GeoWorks 1.x (Ensemble 1.2 profile, UI 693.0).
; Idea and behaviour after the public-domain "Token Deleter" by Marcus Groeber
; (FreeGEOS Appl/SDK_C/TokenDel); this is a new 8086 implementation.
;
; Shows all entries of the token database (SYSTEM\TOKEN.DB) as icons.
; Click or arrow keys select, Del (or L) asks, J / Enter deletes, N / Esc cancels.
; PgUp/PgDn/Home/End page through the list, F5 (or R) reloads.
;
; ABI FINDINGS (from the user's GeoWorks 1.28 files, not from the SDK inventory):
;  UI.GEO 693.0, resource 2 (fixed) holds the token routines:
;   ui#115 TokenLookupMoniker  AX,BX=chars SI=manuf DH=DisplayType BP=search flags
;                              -> CX:DX = DB group:item, CF=1 not found
;   ui#117 TokenRemoveToken    AX,BX=chars SI=manuf (not used: its search
;                              stops at the first entry with equal chars)
;   ui#120 TokenLockTokenMoniker CX:DX -> DS:*BX moniker
;   ui#121 TokenUnlockTokenMoniker DS
;   UI keeps the token file handle in its DGROUP at 1338h; the segment of DGROUP
;   is the relocated immediate of "mov bx,1" at res2:0972h.  All of this is
;   checked byte by byte before use.
;  The token map (DBLockMap) is an array of 1Ah-byte entries (type 0:
;   chars[4], manuf, group, item, flags, ...) mixed with 8-byte group records
;   (type 1), exactly as UI's own search loop walks it.
;  dbase#17/#16 get/set the thread's current DB file, #13 DBLockMap, #4 DBUnlock.
;  kernel#245 draws a moniker GString: DI=GState DS:SI=GString AX,BX=pos BP=8000h
;   (register use copied from GeoManager DESKTOPG.GEO).
;  MSG 440Ch to the application object returns AH=DisplayType (as in GeoManager).
%include "ensemble12.inc"
%define PROCESS_CLASS 0x40
%define MAXTOK 1600
%define CW 76                    ; cell width / height
%define CHT 62
%define HDR 44                   ; header height
%define MX 6                     ; left margin
%define BGCOL 15                 ; white
%define HDCOL 7                  ; light grey
%define SELCOL 11                ; light cyan
%define LINECOL 8                ; dark grey
%define BADCOL 4                 ; red
%define NONE 0xffff
%define BUFLEN 120
%define BMPMAX 4096

G1_METHOD 0x0a01, app_open
G1_METHOD 0x0a03, app_close
G1_METHOD 0x0004, meta_attach
G1_METHOD 0x0057, view_closed
G1_METHOD 0x0049, view_exposed
G1_METHOD 0x007b, kbd_char
G1_METHOD 0x00c3, start_select

; ================================================================ messages
app_open:
 push es
 pop ds
 mov di,PROCESS_CLASS
 KCALL 489                       ; ObjCallSuperNoLock
 call get_dtype
 call load_tokens
 retf

app_close:
 mov word [cs:win],0
 xor cx,cx
 retf

meta_attach:
 mov di,PROCESS_CLASS
 KCALL 489
 retf

view_closed:
 mov word [cs:win],0
 mov di,PROCESS_CLASS
 KCALL 489
 retf

view_exposed:
 mov [cs:win],cx
 mov di,cx
 KCALL 211                       ; GrCreateState
 call bounds
 call layout
 call doc_size
 KCALL 446                       ; GrBeginUpdate
 call draw_all
 KCALL 447                       ; GrEndUpdate
 KCALL 212                       ; GrDestroyState
 ; the view scrolled by itself (scroll bar, keys, wheel): it moved the old
 ; picture including the header, so paint everything at the new position
 mov ax,[cs:orgy]
 cmp ax,[cs:painty]
 je .r
 call redraw_all
.r:
 retf

; CX = x, DX = y in document coordinates.  Returns AX = MRF_PROCESSED.
start_select:
 mov byte [cs:msgstate],0
 mov byte [cs:confirm],0
 mov ax,dx
 sub ax,[cs:orgy]
 cmp ax,HDR                      ; click into the header
 jl .nohit
 sub dx,HDR
 jb .nohit
 mov [cs:lasty],dx
 sub cx,MX
 jb .nohit
 mov ax,cx
 xor dx,dx
 mov bx,CW
 div bx                          ; AX = column
 cmp ax,[cs:cols]
 jae .nohit
 mov cx,ax                       ; CX = column
 mov ax,[cs:lasty]
 xor dx,dx
 mov bx,CHT
 div bx                          ; AX = row
 mul word [cs:cols]
 add ax,cx
 cmp ax,[cs:ntok]
 jae .nohit
 call set_sel
 jmp .out
.nohit:
 call redraw_header
.out:
 mov ax,0x8000
 retf

kbd_char:
 mov [cs:entds],ds               ; for passing keys on to the view
 mov [cs:entes],es
 test dl,0x81                    ; key release / state key
 jz .press
 jmp pass_event
.press:
 mov al,cl
 cmp byte [cs:confirm],0
 je .normal
 ; ---- waiting for J/N
 mov byte [cs:confirm],0
 cmp al,'j'
 je .yes
 cmp al,'J'
 je .yes
 cmp al,0x0d
 je .yes
 call redraw_header              ; anything else = no
 retf
.yes:
 call delete_sel
 retf
.normal:
 cmp al,0x90
 jb .chars
 cmp al,0x97
 ja .chars2
 sub al,0x90                     ; up down right left home end pgup pgdn
 xor ah,ah
 mov bx,ax
 shl bx,1
 jmp [cs:navtab+bx]
.chars2:
 test ch,ch                      ; control characters only (charset <> 0)
 jz .chars
 cmp al,0x9a                     ; VC_DEL
 je .del
 cmp al,0x84                     ; VC_F5
 je .reload
 jmp pass_event
.chars:
 cmp al,0x1b
 je .esc
 or al,0x20
 cmp al,'l'
 je .del
 cmp al,'r'
 je .reload
 cmp al,' '
 je .next
 cmp al,'+'
 je .next
 cmp al,'-'
 je .prev
 retf
.next:
 mov al,0x97                     ; one window down: the view scrolls
 call pass_key
 retf
.prev:
 mov al,0x96
 call pass_key
 retf
.esc:
 mov byte [cs:msgstate],0
 call redraw_header
 retf
.del:
 cmp word [cs:sel],NONE
 je .out
 mov byte [cs:confirm],1
 mov byte [cs:msgstate],0
 call redraw_header
.out:
 retf
.reload:
 call load_tokens
 mov byte [cs:msgstate],0
 call clamp_sel
 call doc_size
 call redraw_all
 retf

; the unchanged key event to the superclass: the view handles it
; (page keys, keys we do not use)
pass_event:
 mov ds,[cs:entds]
 mov es,[cs:entes]
 mov ax,0x007b
 mov di,PROCESS_CLASS
 KCALL 489                       ; ObjCallSuperNoLock
 retf

; AL = virtual key: sent like a key press to the superclass, so that the
; view scrolls (arrow key = one row, page key = one window)
pass_key:
 push ds
 push es
 push bx
 push si
 push bp
 mov cl,al
 mov ch,0xff                     ; control character set
 xor dx,dx                       ; pressed, no shift state
 xor bp,bp
 mov ds,[cs:entds]
 mov es,[cs:entes]
 mov ax,0x007b
 mov di,PROCESS_CLASS
 KCALL 489
 pop bp
 pop si
 pop bx
 pop es
 pop ds
 ret

navtab: dw nav_up, nav_down, nav_right, nav_left, nav_home, nav_end, nav_page, nav_page

nav_page:                        ; Bild auf / Bild ab: the view scrolls
 jmp pass_event
nav_up:
 mov ax,[cs:cols]
 neg ax
 jmp nav_rel
nav_down:
 mov ax,[cs:cols]
 jmp nav_rel
nav_right:
 mov ax,1
 jmp nav_rel
nav_left:
 mov ax,-1
 jmp nav_rel
nav_home:
 xor ax,ax
 jmp nav_abs
nav_end:
 mov ax,[cs:ntok]
 dec ax
 jmp nav_abs
nav_rel:                         ; AX = signed step
 mov bx,[cs:sel]
 cmp bx,NONE
 jne .have
 call first_visible
 jmp nav_abs
.have:
 add ax,bx
 test ax,ax
 jns .pos
 xor ax,ax
.pos:
 cmp ax,[cs:ntok]
 jb nav_abs
 mov ax,[cs:ntok]
 dec ax
nav_abs:
 cmp word [cs:ntok],0
 je .none
 mov byte [cs:msgstate],0
 call set_sel
 call make_visible
.none:
 retf

; ================================================================ selection
; AX = new selection index (valid).  Redraws the old and the new cell.
set_sel:
 mov bx,[cs:sel]
 mov [cs:sel],ax
 mov di,[cs:win]
 test di,di
 jz .done
 KCALL 211
 call getorg
 cmp bx,NONE
 je .noold
 mov ax,bx
 call draw_cell
.noold:
 mov ax,[cs:sel]
 call draw_cell
 call draw_header                ; cells may reach under the header
 KCALL 212
.done:
 ret

clamp_sel:
 mov ax,[cs:sel]
 cmp ax,NONE
 je .ok
 cmp ax,[cs:ntok]
 jb .ok
 mov ax,[cs:ntok]
 dec ax                          ; 0 tokens -> FFFF = NONE
 mov [cs:sel],ax
.ok:
 ret

; AX = index of the first token row that is fully visible
first_visible:
 mov ax,[cs:orgy]
 add ax,CHT-1
 xor dx,dx
 mov bx,CHT
 div bx
 mul word [cs:cols]
 cmp ax,[cs:ntok]
 jb .ok
 xor ax,ax
.ok:
 ret

; scrolls the view until the selected row is visible below the header:
; the view moves one row (CHT, its scroll step) per arrow key
make_visible:
 mov ax,[cs:sel]
 cmp ax,NONE
 je .r
 cmp word [cs:win],0
 je .r
 xor dx,dx
 div word [cs:cols]
 mov bx,CHT
 mul bx
 add ax,HDR                      ; AX = top of the row (document)
 mov cx,[cs:orgy]
 add cx,HDR                      ; CX = first free line below the header
 cmp ax,cx
 jb .up
 add ax,CHT
 mov cx,[cs:orgy]
 add cx,[cs:winh]                ; CX = bottom of the window
 cmp ax,cx
 jbe .r
 sub ax,cx                       ; pixels missing below
 mov dl,0x91                     ; VC_DOWN
 jmp .count
.up:
 sub cx,ax                       ; pixels missing above
 mov ax,cx
 mov dl,0x90                     ; VC_UP
.count:
 add ax,CHT-1
 push dx
 xor dx,dx
 mov bx,CHT
 div bx
 pop dx
 mov cx,ax                       ; CX = rows to scroll
 cmp cx,4
 jbe .rows
 ; far away (Pos1, Ende): whole windows first
 mov ax,[cs:winh]
 sub ax,HDR
 mov bx,CHT
 push dx
 xor dx,dx
 div bx                          ; rows per window (roughly)
 pop dx
 test ax,ax
 jz .rows
 mov bx,ax
 mov ax,cx
 add ax,bx
 dec ax                          ; rounded up: the view stops at the ends
 push dx
 xor dx,dx
 div bx
 mov cx,ax                       ; CX = whole windows
 pop dx
 add dl,6                        ; VC_UP->VC_PREVIOUS, VC_DOWN->VC_NEXT
 jcxz .rest
.page:
 push cx
 push dx
 mov al,dl
 call pass_key
 pop dx
 pop cx
 loop .page
.rest:
 sub dl,6
 ; the exact page size of the view is not known: the next arrow key
 ; corrects the rest
 jmp .r
.rows:
 jcxz .r
.row:
 push cx
 push dx
 mov al,dl
 call pass_key
 pop dx
 pop cx
 loop .row
.r:
 ret

delete_sel:
 mov ax,[cs:sel]
 cmp ax,NONE
 je .out
 call tokptr                     ; SI -> entry
 mov ax,[cs:si]
 mov [cs:deltok],ax
 mov bx,[cs:si+2]
 mov [cs:deltok+2],bx
 mov si,[cs:si+4]
 mov [cs:deltok+4],si
 mov byte [cs:dupflag],0
 push word [cs:ntok]
 mov ax,[cs:sel]
 call remove_entry               ; removes exactly the selected entry
 call load_tokens
 pop ax
 mov byte [cs:msgstate],1        ; success = one entry less
 cmp ax,[cs:ntok]
 ja .ok
 mov byte [cs:msgstate],2
.ok:
 call clamp_sel
 call doc_size
 call redraw_all
.out:
 ret

; Removes the AX-th token entry of the map (same steps as UI's
; TokenRemoveToken, ui#117, whose search stops at the first entry with the
; same four characters even if the manufacturer differs - so e.g. "TIME",0
; could never be removed while "TIME",222 comes first).
; The entry must still hold [deltok].
remove_entry:
 cmp byte [cs:dberr],0
 je .go
 ret
.go:
 push ds
 push es
 mov [cs:delidx],ax
 LC 1,17                         ; BX = current DB file
 push bx
 LC 1,19                         ; AX = current group setting
 push ax
 mov bx,[cs:tokfile]
 LC 1,16                         ; current file = token DB
 xor ax,ax
 LC 1,18
 LC 1,13                         ; DBLockMap -> ES:*DI
 test di,di
 jnz .havemap
 jmp .restore
.havemap:
 LC 1,5                          ; DBDirty
 mov si,[es:di]                  ; SI = chunk start
 mov [cs:mapstart],si
 mov cx,[es:si-2]
 dec cx
 dec cx
 mov [cs:mapsize],cx
 add cx,si                       ; CX = end
 mov dx,[cs:delidx]
.find:
 cmp si,cx
 jae .notfound
 cmp word [es:si],0
 jne .grp
 test dx,dx
 jz .found
 dec dx
 add si,0x1a
 jmp .find
.grp:
 add si,8
 jmp .find
.notfound:
 LC 1,4
 jmp .restore
.found:
 mov ax,[es:si+2]                ; still the expected token?
 cmp ax,[cs:deltok]
 jne .notfound
 mov ax,[es:si+4]
 cmp ax,[cs:deltok+2]
 jne .notfound
 mov ax,[es:si+6]
 cmp ax,[cs:deltok+4]
 jne .notfound
 mov ax,[es:si+8]
 mov [cs:lgrp],ax                ; moniker list
 mov ax,[es:si+0xa]
 mov [cs:litem],ax
 ; close the gap in the map chunk
 mov di,si
 add si,0x1a
 sub cx,si                       ; bytes behind the entry
 push es
 pop ds
 cld
 rep movsb
 LC 1,4                          ; DBUnlock map
 mov cx,[cs:mapsize]
 sub cx,0x1a
 LC 1,12                         ; AX:DI = map item
 LC 1,7                          ; DBReAlloc to the smaller size
 ; free the monikers and the moniker list
 mov ax,[cs:lgrp]
 mov di,[cs:litem]
 LC 1,3                          ; DBLock -> ES:*DI
 LC 1,5
 mov si,[es:di]
 mov cx,[es:si-2]
 dec cx
 dec cx
 add cx,si
.free:
 cmp si,cx
 jae .freed
 mov ax,[es:si+2]
 mov di,[es:si+4]
 LC 1,8                          ; DBFree moniker
 add si,6
 jmp .free
.freed:
 LC 1,4
 mov ax,[cs:lgrp]
 mov di,[cs:litem]
 LC 1,8                          ; DBFree list
 mov ax,[cs:lgrp]                ; registers as in UI's routine
 mov bx,ax
 mov di,[cs:litem]
 mov dx,di
 LC 1,1
 LC 1,17                         ; as UI does after removing a token
 mov al,0x80
 KCALL 84
.restore:
 pop ax
 LC 1,18
 pop bx
 LC 1,16
 pop es
 pop ds
 ret

; sets [dupflag] if [deltok] occurs more than once in the list
count_dups:
 mov byte [cs:dupflag],0
 mov cx,[cs:ntok]
 jcxz .out
 mov si,tokens
 xor dx,dx
.l:
 mov ax,[cs:si]
 cmp ax,[cs:deltok]
 jne .n
 mov ax,[cs:si+2]
 cmp ax,[cs:deltok+2]
 jne .n
 mov ax,[cs:si+4]
 cmp ax,[cs:deltok+4]
 jne .n
 inc dx
.n:
 add si,6
 loop .l
 cmp dx,1
 jbe .out
 mov byte [cs:dupflag],1
.out:
 ret

; AX = index -> SI = offset of the 6-byte entry in CS
tokptr:
 mov si,ax
 shl si,1
 add si,ax
 shl si,1
 add si,tokens
 ret

; ================================================================ token data
get_dtype:
 mov bx,4                        ; application resource
 KCALL 150                       ; GeodeGetResourceHandle
 mov si,0x24
 mov ax,0x440c                   ; get display type (GeoManager does the same)
 xor cx,cx
 xor dx,dx
 xor bp,bp
 mov di,0x8000                   ; MF_CALL
 KCALL 169                       ; ObjMessage
 test ah,ah
 jnz .ok
 mov ah,0x46                     ; fallback: standard VGA, 4-bit colour
.ok:
 mov [cs:dtype],ah
 ret

; Copies token chars/manufacturer of every map entry to [tokens].
load_tokens:
 push ds
 push es
 mov word [cs:ntok],0
 mov byte [cs:more],0
 mov byte [cs:dberr],1
 ; ---- locate UI's token file handle and check the code it comes from
 cmp word [cs:uiref+1],0x08e2    ; relocated offset of ui#121
 jne .bad
 mov es,[cs:uiref+3]             ; segment of UI resource 2
 cmp byte [es:0x0972],0xbb       ; mov bx,DGROUP
 jne .bad
 cmp word [es:0x0975],0xdb8e     ; mov ds,bx
 jne .bad
 cmp word [es:0x097e],0x1e8b     ; mov bx,[1338h]
 jne .bad
 cmp word [es:0x0980],0x1338
 jne .bad
 mov es,[es:0x0973]
 mov ax,[es:0x1338]
 test ax,ax
 jz .bad
 mov [cs:tokfile],ax
 mov byte [cs:dberr],0
 ; ---- walk the map
 LC 1,17                         ; BX = current DB file
 push bx
 mov bx,[cs:tokfile]
 LC 1,16                         ; current DB file = token DB
 LC 1,13                         ; DBLockMap -> ES:*DI
 test di,di
 jz .nomap
 mov si,[es:di]
 mov cx,[es:si-2]
 dec cx
 dec cx
 add cx,si                       ; CX = end of chunk
 mov di,tokens
 xor dx,dx                       ; count
.loop:
 cmp si,cx
 jae .done
 cmp word [es:si],0
 jne .group
 cmp dx,MAXTOK
 jb .copy
 mov byte [cs:more],1
 jmp .skip
.copy:
 mov ax,[es:si+2]
 mov [cs:di],ax
 mov ax,[es:si+4]
 mov [cs:di+2],ax
 mov ax,[es:si+6]
 mov [cs:di+4],ax
 add di,6
 inc dx
.skip:
 add si,0x1a
 jmp .loop
.group:
 add si,8
 jmp .loop
.done:
 mov [cs:ntok],dx
 LC 1,4                          ; DBUnlock (ES)
.nomap:
 pop bx
 LC 1,16                         ; restore current DB file
.bad:
 pop es
 pop ds
 ret

; never executed: its relocated operand gives the address of ui#121
 ret
uiref:
 LC 0,121

; ================================================================ layout
layout:
 mov ax,[cs:winw]
 sub ax,2*MX
 jnc .w
 xor ax,ax
.w:
 xor dx,dx
 mov bx,CW
 div bx
 test ax,ax
 jnz .w1
 inc ax
.w1:
 mov [cs:cols],ax
 ret

; document size for the view's scroll bar: header plus all token rows, at
; least the window; told to the view only when it changed (MSG 0x421F,
; CX x DX, as in Translator and PDF-Betrachter)
doc_size:
 mov ax,[cs:ntok]
 add ax,[cs:cols]
 dec ax
 xor dx,dx
 div word [cs:cols]              ; rows
 mov bx,CHT
 mul bx
 test dx,dx
 jnz .big
 add ax,HDR+4
 jc .big
 cmp ax,32000
 jbe .h
.big:
 mov ax,32000                    ; GEOS coordinates are signed
.h:
 cmp ax,[cs:winh]
 jae .h2
 mov ax,[cs:winh]
.h2:
 mov dx,ax
 ; width: the largest view (project.json max_width), not the current window:
 ; a document as narrow as the window would hold the view at its old width
 ; when the window is maximized.  Columns follow the visible width.
 mov cx,2048
 cmp cx,[cs:docw]
 jne .send
 cmp dx,[cs:doch]
 je .r
.send:
 mov [cs:docw],cx
 mov [cs:doch],dx
 push bx
 push si
 push di
 push bp
 push cx
 push dx
 mov bx,3                        ; interface resource
 KCALL 150                       ; GeodeGetResourceHandle
 pop dx
 pop cx
 mov si,0x28                     ; the GenView
 xor bp,bp
 mov ax,0x421f                   ; set document size
 xor di,di                       ; send (queued)
 KCALL 169                       ; ObjMessage
 pop bp
 pop di
 pop si
 pop bx
.r:
 ret

; ================================================================ drawing
redraw_all:
 mov di,[cs:win]
 test di,di
 jz .none
 KCALL 211
 call getorg
 call draw_all
 KCALL 212
.none:
 ret

redraw_header:
 mov di,[cs:win]
 test di,di
 jz .none
 KCALL 211
 call getorg
 call draw_header
 KCALL 212
.none:
 ret

; DI = GState; keeps BX, reads the visible area
getorg:
bounds:
 push bx
 push cx
 push dx
 push di
 KCALL 440                       ; GrGetWinBounds (document coordinates)
 pop di
 mov [cs:orgx],ax
 mov [cs:orgy],bx
 sub cx,ax
 inc cx
 mov [cs:winw],cx
 sub dx,bx
 inc dx
 mov [cs:winh],dx
 pop dx
 pop cx
 pop bx
 ret

; DI = GState.  Draws the visible token rows, then the header on top.
draw_all:
 mov ax,[cs:orgy]
 mov [cs:painty],ax
 mov al,BGCOL
 call areacol
 mov ax,[cs:orgx]
 mov bx,[cs:orgy]
 mov cx,ax
 add cx,[cs:winw]
 mov dx,bx
 add dx,[cs:winh]
 KCALL 336                       ; GrFillRect
 ; first row: the one under the header (row r spans HDR+r*CHT .. +CHT)
 mov ax,[cs:orgy]
 xor dx,dx
 mov bx,CHT
 div bx
 mul word [cs:cols]
 push ax                         ; first index
 ; rows down to the bottom of the window
 mov ax,[cs:winh]
 add ax,CHT-1
 xor dx,dx
 mov bx,CHT
 div bx
 inc ax
 mul word [cs:cols]
 mov cx,ax                       ; number of cells
 pop ax
.cell:
 cmp ax,[cs:ntok]
 jae .done
 push ax
 push cx
 call draw_cell
 pop cx
 pop ax
 inc ax
 loop .cell
.done:
 call draw_header
 ret

; AL = palette index
areacol:
 xor ah,ah
 KCALL 355                       ; GrSetAreaColor
 ret

; AX = token index, DI = GState (document coordinates)
draw_cell:
 push ax
 mov bx,ax
 xor dx,dx
 div word [cs:cols]              ; AX = row, DX = column
 push dx
 mov cx,CHT
 mul cx
 add ax,HDR
 mov [cs:cy],ax
 pop ax
 mov cx,CW
 mul cx
 add ax,MX
 mov [cs:cx0],ax
 ; background
 mov al,BGCOL
 pop bx
 push bx
 cmp bx,[cs:sel]
 jne .bg
 mov al,SELCOL
.bg:
 call areacol
 mov ax,[cs:cx0]
 mov bx,[cs:cy]
 mov cx,ax
 add cx,CW-2
 mov dx,bx
 add dx,CHT-2
 KCALL 336
 ; icon
 pop ax
 push ax
 call tokptr
 call draw_icon
 ; label: 4 token chars
 pop ax
 call tokptr
 mov ax,[cs:si]
 mov [cs:lbl],ax
 mov ax,[cs:si+2]
 mov [cs:lbl+2],ax
 mov byte [cs:lbl+4],0
 mov ax,[cs:cx0]
 add ax,CW/2-14
 mov bx,[cs:cy]
 add bx,44
 mov si,lbl
 call text
 ret

; SI -> token entry, [cx0]/[cy] = cell origin, DI = GState
draw_icon:
 push di
 push ds
 mov ax,[cs:si]
 mov bx,[cs:si+2]
 mov si,[cs:si+4]
 mov dh,[cs:dtype]
 push bp
 mov bp,0x1040                   ; large icon, as GeoManager
 LC 0,115                        ; TokenLookupMoniker -> CX:DX
 pop bp
 jc .none
 LC 0,120                        ; TokenLockTokenMoniker -> DS:*BX
 mov si,[bx]
 test byte [si],0x40             ; GString moniker?
 jz .unlock
 call check_gs                   ; damaged bitmap data?
 jnc .draw
 mov byte [cs:badicon],1
 jmp .unlock
.draw:
 mov ax,CW
 sub ax,[si+1]                   ; width
 sar ax,1
 jns .x
 xor ax,ax
.x:
 add ax,[cs:cx0]
 mov bx,42
 sub bx,[si+3]                   ; height
 sar bx,1
 jns .y
 xor bx,bx
.y:
 add bx,[cs:cy]
 mov [cs:ix],ax
 mov [cs:iy],bx
 ; a single bitmap element is unpacked here and drawn uncompressed later
 cmp byte [si+5],0x1a
 jne .gs
 mov cx,[si+6]
 lea bx,[si+8]
 mov di,bx
 add di,cx
 cmp byte [di],0                 ; end of GString right after it?
 jne .gs
 call decode_bmp
 jc .gs
 mov byte [cs:havebmp],1
 jmp .unlock
.gs:
 mov ax,[cs:ix]
 mov bx,[cs:iy]
 add si,5
 push bp
 mov bp,0x8000
 KCALL 245                       ; draw moniker GString
 pop bp
.unlock:
 LC 0,121                        ; TokenUnlockTokenMoniker (DS)
 pop ds
 pop di
 cmp byte [cs:havebmp],0
 je .nobmp
 mov byte [cs:havebmp],0
 push ds
 push cs
 pop ds
 mov si,bmpbuf
 mov ax,[cs:ix]
 mov bx,[cs:iy]
 xor cx,cx
 xor dx,dx                       ; no callback
 KCALL 326                       ; GrDrawBitmap
 pop ds
 ret
.nobmp:
 cmp byte [cs:badicon],0
 je .ret
 mov byte [cs:badicon],0
 mov ax,BADCOL                   ; damaged icon: red frame with a cross
 KCALL 346
 call frame                      ; damaged icon: double red frame
 mov ax,[cs:cx0]
 add ax,CW/2-17
 mov bx,[cs:cy]
 add bx,9
 mov cx,ax
 add cx,34
 mov dx,bx
 add dx,24
 KCALL 316
.ret:
 ret
.none:
 pop ds
 pop di
 mov ax,LINECOL                  ; no moniker: grey frame
 KCALL 346                       ; GrSetLineColor
 call frame
 ret

frame:
 mov ax,[cs:cx0]
 add ax,CW/2-20
 mov bx,[cs:cy]
 add bx,6
 mov cx,ax
 add cx,40
 mov dx,bx
 add dx,30
 KCALL 316                       ; GrDrawRect
 ret

; DS:SI -> VisMoniker (GString).  CF=1 if a bitmap element would unpack
; to more bytes than the bitmap holds (such data overwrites memory in the
; kernel; e.g. token "ICO2",254 on the 1.28 test system).  Elements other
; than bitmaps end the check.  Keeps all registers.
check_gs:
 push ax
 push bx
 push cx
 push dx
 push si
 push di
 push bp
 add si,5
.elem:
 cmp byte [si],0x1a              ; GString bitmap element
 jne .ok
 mov cx,[si+1]                   ; element size
 lea bx,[si+3]
 add si,3
 add si,cx
 jc .bad
 call check_bmp
 jc .bad
 jmp .elem
.ok:
 clc
 jmp .out
.bad:
 stc
.out:
 pop bp
 pop di
 pop si
 pop dx
 pop cx
 pop bx
 pop ax
 ret

; DS:BX -> bitmap, CX = size.  CF=1 if damaged.  Uses AX DX DI BP, keeps SI.
check_bmp:
 push si
 cmp cx,6
 jb .bad
 mov ax,[bx]                     ; width
 test ax,ax
 jz .bad
 cmp ax,1024
 ja .bad
 cmp word [bx+2],0
 je .bad
 cmp word [bx+2],1024
 ja .bad
 mov bp,ax                       ; BP = width
 mov dl,[bx+5]                   ; BMType
 mov dh,dl
 and dl,7
 cmp dl,0
 je .bits
 cmp dl,1
 jne .b8
 shl ax,1                        ; 4 bit per pixel
 shl ax,1
 jmp .bits
.b8:
 cmp dl,2
 jne .bad
 mov ax,bp                       ; 8 bit per pixel
 mov dx,8
 push dx
 mul dx
 pop dx
 mov dh,[bx+5]
.bits:
 add ax,7
 shr ax,1
 shr ax,1
 shr ax,1                        ; bytes per row of pixels
 test dh,0x10                    ; mask present?
 jz .nomask
 mov di,bp
 add di,7
 shr di,1
 shr di,1
 shr di,1
 add ax,di
.nomask:
 mul word [bx+2]                 ; DX:AX = unpacked size
 test dx,dx
 jnz .bad
 mov di,ax                       ; DI = unpacked size
 mov al,[bx+4]                   ; compaction
 cmp al,0
 je .raw
 cmp al,1
 jne .bad
 ; ---- PackBits: count output bytes, never beyond DI
 lea si,[bx+6]
 mov bp,bx
 add bp,cx                       ; BP = end of data
 xor dx,dx                       ; DX = bytes produced
.run:
 cmp dx,di
 jae .good
 cmp si,bp
 jae .good                       ; short data: harmless for memory
 mov al,[si]
 inc si
 cmp al,0x80
 je .run
 jb .lit
 mov ah,0
 neg al                          ; 257-n = (256-n)+1
 mov ah,0
 inc ax
 inc si
 jmp .add
.lit:
 mov ah,0
 inc ax
 add si,ax
.add:
 add dx,ax
 jc .bad
 cmp dx,di
 ja .bad
 jmp .run
.raw:
 mov ax,cx
 sub ax,6
 cmp di,ax
 ja .bad
.good:
 pop si
 clc
 ret
.bad:
 pop si
 stc
 ret

; DS:BX -> bitmap, CX = size.  Unpacks it into [CS:bmpbuf] (header with
; compaction 0).  CF=1 if damaged or too big.  Keeps SI.
decode_bmp:
 push si
 push es
 call check_bmp                  ; DI = unpacked size
 jc .bad
 cmp di,BMPMAX
 ja .bad
 push cs
 pop es
 mov ax,[bx]
 mov [cs:bmpbuf],ax
 mov ax,[bx+2]
 mov [cs:bmpbuf+2],ax
 mov byte [cs:bmpbuf+4],0
 mov al,[bx+5]
 mov [cs:bmpbuf+5],al
 mov dx,bmpbuf+6
 add dx,di                       ; DX = end of output
 mov bp,bx
 add bp,cx                       ; BP = end of input
 lea si,[bx+6]
 mov di,bmpbuf+6
 cld
 cmp byte [bx+4],0
 jne .pack
 mov cx,dx
 sub cx,di
 rep movsb                       ; size checked by check_bmp
 jmp .good
.pack:
 cmp di,dx
 jae .good
 cmp si,bp
 jae .fill
 lodsb
 cmp al,0x80
 je .pack
 jb .lit
 neg al
 mov ah,0
 inc ax
 mov cx,ax
 lodsb
 jmp .rep
.lit:
 mov ah,0
 inc ax
 mov cx,ax
 mov ax,bp
 sub ax,si
 cmp cx,ax
 jbe .lcopy
 mov cx,ax                       ; truncated input
.lcopy:
 mov ax,dx
 sub ax,di
 cmp cx,ax
 jbe .lc2
 mov cx,ax
.lc2:
 rep movsb
 jmp .pack
.rep:
 push ax
 mov ax,dx
 sub ax,di
 cmp cx,ax
 pop ax
 jbe .rc
 mov cx,dx
 sub cx,di
.rc:
 rep stosb
 jmp .pack
.fill:
 mov cx,dx
 sub cx,di
 xor al,al
 rep stosb
.good:
 pop es
 pop si
 clc
 ret
.bad:
 pop es
 pop si
 stc
 ret

; AX,BX = position, SI = NUL-terminated string in CS, DI = GState
text:
 push ds
 push cs
 pop ds
 push ax
 push bx
 xor ax,ax
 KCALL 359                       ; GrSetTextColor black
 pop bx
 pop ax
 xor cx,cx
 KCALL 330                       ; GrDrawText
 pop ds
 ret

draw_header:
 mov al,HDCOL
 call areacol
 mov ax,[cs:orgx]
 mov bx,[cs:orgy]
 mov cx,ax
 add cx,[cs:winw]
 mov dx,bx
 add dx,HDR
 KCALL 336
 ; ---- line 1: count and number of the selected token
 call buf_reset
 mov si,s_title
 call buf_str
 cmp byte [cs:dberr],0
 jne .l1done
 mov ax,[cs:ntok]
 call buf_num
 cmp byte [cs:more],0
 je .nomore
 mov al,'+'
 call buf_chr
.nomore:
 mov si,s_tokens
 call buf_str
 cmp word [cs:sel],NONE
 je .l1done
 mov si,s_page
 call buf_str
 mov ax,[cs:sel]
 inc ax
 call buf_num
.l1done:
 mov ax,MX
 add ax,[cs:orgx]
 mov bx,4
 add bx,[cs:orgy]
 mov si,buf
 call text
 ; ---- line 2: state
 call buf_reset
 cmp byte [cs:dberr],0
 je .noerr
 mov si,s_dberr
 call buf_str
 jmp .l2
.noerr:
 cmp byte [cs:confirm],0
 je .noconf
 mov si,s_token
 call buf_str
 mov ax,[cs:sel]
 call tokptr
 call buf_tok
 mov si,s_ask
 call buf_str
 jmp .l2
.noconf:
 cmp byte [cs:msgstate],0
 je .nomsg
 mov si,s_token
 call buf_str
 mov si,deltok
 call buf_tok
 mov si,s_deleted
 cmp byte [cs:msgstate],1
 jne .nf
 cmp byte [cs:dupflag],0
 je .m
 mov si,s_deldup
 jmp .m
.nf:
 mov si,s_notfound
.m:
 call buf_str
 jmp .l2
.nomsg:
 cmp word [cs:sel],NONE
 je .help
 mov si,s_sel
 call buf_str
 mov ax,[cs:sel]
 call tokptr
 call buf_tok
 mov si,s_selhelp
 call buf_str
 jmp .l2
.help:
 mov si,s_help
 call buf_str
.l2:
 mov ax,MX
 add ax,[cs:orgx]
 mov bx,22
 add bx,[cs:orgy]
 mov si,buf
 call text
 ret

; ---------------------------------------------------------------- text buffer
buf_reset:
 mov word [cs:bufp],buf
 mov byte [cs:buf],0
 ret

buf_chr:                         ; AL
 mov bx,[cs:bufp]
 cmp bx,buf+BUFLEN-1
 jae .full
 mov [cs:bx],al
 mov byte [cs:bx+1],0
 inc word [cs:bufp]
.full:
 ret

buf_str:                         ; SI -> NUL-terminated string in CS
 mov al,[cs:si]
 test al,al
 jz .end
 call buf_chr
 inc si
 jmp buf_str
.end:
 ret

buf_num:                         ; AX unsigned
 xor cx,cx
 mov bx,10
.div:
 xor dx,dx
 div bx
 push dx
 inc cx
 test ax,ax
 jnz .div
.out:
 pop ax
 add al,'0'
 push cx
 call buf_chr
 pop cx
 loop .out
 ret

buf_tok:                         ; SI -> entry: "ABCD",manuf
 push si
 mov al,'"'
 call buf_chr
 pop si
 push si
 mov cx,4
.c:
 mov al,[cs:si]
 cmp al,' '
 jae .p
 mov al,'?'
.p:
 push cx
 push si
 call buf_chr
 pop si
 pop cx
 inc si
 loop .c
 mov al,'"'
 call buf_chr
 mov al,','
 call buf_chr
 pop si
 mov ax,[cs:si+4]
 call buf_num
 ret

; ================================================================ data
; GEOS character set: 8Ah = a umlaut, 9Ah = o umlaut, 9Fh = u umlaut
s_title:    db 'Token Deleter 2.1  -  ',0
s_tokens:   db ' Token in der Datenbank',0
s_page:     db '   -   Nr. ',0
s_dberr:    db 'Token-Datenbank nicht gefunden: diese UI-Version wird nicht unterst',0x9f,'tzt.',0
s_token:    db 'Token ',0
s_ask:      db ' wirklich l',0x9a,'schen?     J = Ja     N = Nein',0
s_deleted:  db ' wurde gel',0x9a,'scht.',0
s_notfound: db ' konnte nicht gel',0x9a,'scht werden.',0
s_deldup:   db ' gel',0x9a,'scht (der erste von mehreren gleichen Eintr',0x8a,'gen).',0
s_sel:      db 'Gew',0x8a,'hlt: ',0
s_selhelp:  db '     Entf = l',0x9a,'schen',0
s_help:     db 'Klick / Pfeile = ausw',0x8a,'hlen    Entf (L) = l',0x9a,'schen    F5 = neu laden',0

win:      dw 0
winw:     dw 320
winh:     dw 200
lasty:    dw 0
cols:     dw 1
rows:     dw 1
top:      dw 0
sel:      dw NONE
ntok:     dw 0
tokfile:  dw 0
cx0:      dw 0
orgx:     dw 0
painty:   dw 0
docw:     dw 0
doch:     dw 0
entds:    dw 0
entes:    dw 0
orgy:     dw 0
badicon:  db 0
dupflag:  db 0
delidx:   dw 0
mapstart: dw 0
mapsize:  dw 0
lgrp:     dw 0
litem:    dw 0
havebmp:  db 0
ix:       dw 0
iy:       dw 0
cy:       dw 0
bufp:     dw 0
deltok:   dw 0,0,0
dtype:    db 0x46
more:     db 0
dberr:    db 1
confirm:  db 0
msgstate: db 0                   ; 1 deleted, 2 not found
lbl:      db 0,0,0,0,0

buf:      times BUFLEN db 0
tokens:   times MAXTOK*6 db 0

bmpbuf:   times BMPMAX+8 db 0

G1_FINISH
