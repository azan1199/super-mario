bits 16
cpu 8086
org 100h
jmp Start

SCREEN_W equ 320
SCREEN_H equ 200
MAP_W    equ 60
MAP_H    equ 12
MAP_SIZE equ MAP_W * MAP_H
RIGHT_EDGE equ MAP_W * 16 - 16
CAMERA_END equ MAP_W * 16 - SCREEN_W
SKY      equ 54
INK      equ 1
WHITE    equ 15
GOLD     equ 14
KEY_LEFT equ 4Bh
KEY_RIGHT equ 4Dh
KEY_UP equ 48h
KEY_DOWN equ 50h
KEY_SHIFT equ 2Ah
KEY_SPACE equ 39h
KEY_ENTER equ 1Ch
KEY_ESC equ 01h
KEY_P equ 19h

TITLE equ 0
PLAY equ 1
PAUSED_STATE equ 2
DYING equ 3
LIFE_LOST equ 4
WIN_SEQUENCE equ 5
COMPLETE equ 6
GAME_OVER equ 7
EXIT equ 8

; The coordinate has a word for whole pixels and a byte for the fraction.
; This extends 8.8 precision across the full 960-pixel world.
A_X equ 0
A_Y equ 2                      ; Feet, exclusive bottom edge
A_VX equ 4                     ; Signed 8.8 velocity
A_VY equ 6
A_FX equ 8
A_FY equ 9
A_H equ 10
A_W equ 12
A_GROUND equ 14
A_WALL equ 15
A_HIT equ 16                   ; Working-map offset hit from below, FFFFh if none
A_KIND equ 18
A_STATE equ 19
A_TIMER equ 20
A_SIZE equ 22
GOOMBA equ 1
KOOPA equ 2
MUSHROOM equ 3
OFF equ 0
WALK equ 1
FLAT equ 2
SHELL equ 3
SLIDE equ 4
PIT_DIVISOR equ 40960          ; About 29.13 frames per second
GRAVITY equ 62
JUMP_SPEED equ -1450
JUMP_CUT equ -400
MAX_FALL equ 800

buffer_seg dw 0
old_video db 3
old_keyboard dd 0
old_timer dd 0
bios_tick_fraction dw 0
ticks dw 0
last_tick dw 0
frame_ticks dw 1
keys times 128 db 0
previous_keys times 128 db 0
pressed times 128 db 0
frame_keys times 128 db 0
skip_scan db 0
jump_latched db 0
jump_buffer db 0
jump_grace db 0
jump_min_hold db 0

state db TITLE
menu_choice db 0
camera dw 0
score_low dw 0
score_high dw 0
coins dw 0
lives dw 3
hp db 1
seconds dw 300
clock_fraction dw 0
state_timer dw 0
bonus dw 0
invulnerable db 0
stomp_chain db 0
left_facing db 0
previous_feet dw 0
coin_pop_x dw 0
coin_pop_y dw 0
coin_pop_frames db 0
hero times A_SIZE db 0
actors times A_SIZE * 8 db 0
working_map times MAP_SIZE db 0

state_table dw TitleStep, PlayStep, PauseStep, DyingStep, LifeLostStep
            dw WinStep, EndStep, EndStep
stomp_points dw 100,200,400,500,800,1000,2000,4000,5000,8000
flag_points dw 5000,5000,2000,800,400,400,100
enemy_start dw 218,GOOMBA, 377,KOOPA, 460,GOOMBA
            dw 588,GOOMBA, 695,KOOPA, 766,GOOMBA

; PASS pushes one word. The caller pushes arguments right to left.
; These assembly-time macros expand only to ordinary 8086 instructions.
%macro PASS 1
    mov ax,%1
    push ax
%endmacro
%macro SAVE 0
    push bp
    mov bp,sp
    push ax
    push bx
    push cx
    push dx
    push si
    push di
%endmacro
%macro BACK 0
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    pop bp
    ret
%endmacro

; Start | Set up DOS memory, VGA and the handlers, then run frames.
; Inputs: DOS COM entry. Output: DOS exit status. Registers: program entry.
Start:
    cli
    mov ax,cs
    mov ss,ax
    mov sp,stack_top
    mov ds,ax
    mov es,ax
    sti
    mov bx,(program_end - $$ + 100h + 15) / 16
    mov ah,4Ah
    int 21h
    jc .failed
    mov bx,4000
    mov ah,48h
    int 21h
    jc .failed
    mov [buffer_seg],ax
    mov ah,0Fh
    int 10h
    mov [old_video],al
    mov ax,0013h
    int 10h
    call InstallHandlers
    call NewGame
    mov byte [state],TITLE
.frame:
    call WaitFrame
    call ReadKeys
    xor ah,ah
    mov al,[state]
    cmp al,EXIT
    je .exit
    mov bx,ax
    shl bx,1
    call word [state_table+bx]
    cmp byte [state],EXIT
    je .exit
    call DrawFrame
    jmp .frame
.exit:
    call RestoreHandlers
    xor ah,ah
    mov al,[old_video]
    int 10h
    mov es,[buffer_seg]
    mov ah,49h
    int 21h
    mov ax,4C00h
    int 21h
.failed:
    mov dx,memory_error
    mov ah,09h
    int 21h
    mov ax,4C01h
    int 21h
memory_error db 'Unable to allocate the VGA back buffer.',13,10,'$'

; InstallHandlers | Save and replace INT 09h and INT 08h.
; Inputs/outputs: vector state. Registers changed: none.
InstallHandlers:
    SAVE
    push es
    mov ax,3509h
    int 21h
    mov [old_keyboard],bx
    mov [old_keyboard+2],es
    mov ax,3508h
    int 21h
    mov [old_timer],bx
    mov [old_timer+2],es
    mov ax,2509h
    mov dx,KeyboardISR
    int 21h
    mov ax,2508h
    mov dx,TimerISR
    int 21h
    cli
    mov al,36h
    out 43h,al
    mov ax,PIT_DIVISOR
    out 40h,al
    mov al,ah
    out 40h,al
    sti
    pop es
    BACK

; RestoreHandlers | Reinstall the original vectors before exit.
; Inputs: saved far pointers. Outputs: restored vectors. Registers: none.
RestoreHandlers:
    SAVE
    push ds
    lds dx,[old_keyboard]
    mov ax,2509h
    int 21h
    pop ds
    push ds
    lds dx,[old_timer]
    mov ax,2508h
    int 21h
    pop ds
    cli
    mov al,36h
    out 43h,al
    xor al,al                  ; Zero encodes the standard divisor of 65,536
    out 40h,al
    out 40h,al
    sti
    BACK

; KeyboardISR | Update the held-key table from a Set 1 scan code.
; Inputs: port 60h. Outputs: held keys and PIC EOI. Registers: none.
KeyboardISR:
    push ax
    push bx
    in al,60h
    cmp al,0E1h
    jne .prefix
    mov byte [cs:skip_scan],5
    jmp .ack
.prefix:
    cmp byte [cs:skip_scan],0
    je .normal
    dec byte [cs:skip_scan]
    jmp .ack
.normal:
    cmp al,0E0h
    je .ack
    xor bh,bh
    mov bl,al
    and bl,7Fh
    test al,80h
    jnz .release
    cmp byte [cs:keys+bx],0
    jne .ack
    mov byte [cs:keys+bx],1
    cmp bl,KEY_SPACE
    jne .ack
    mov byte [cs:jump_latched],1
    jmp .ack
.release:
    mov byte [cs:keys+bx],0
.ack:
    in al,61h
    mov ah,al
    or al,80h
    out 61h,al
    mov al,ah
    out 61h,al
    mov al,20h
    out 20h,al
    pop bx
    pop ax
    iret

; TimerISR | Count a game frame and keep BIOS time at its original pace.
; Inputs: IRQ0. Outputs: frame tick and BIOS timer chain. Registers: none.
TimerISR:
    pushf
    inc word [cs:ticks]
    add word [cs:bios_tick_fraction],PIT_DIVISOR
    jc .chain
    push ax
    mov al,20h
    out 20h,al
    pop ax
    popf
    iret
.chain:
    popf
    jmp far [cs:old_timer]

; WaitFrame | Wait for a hardware interrupt until a new timer tick arrives.
; Inputs: ticks. Outputs: last_tick. Registers: none.
WaitFrame:
    push ax
.wait:
    cli
    mov ax,[ticks]
    cmp ax,[last_tick]
    jne .ready
    sti
    hlt
    jmp .wait
.ready:
    push ax
    sub ax,[last_tick]
    mov [frame_ticks],ax
    pop ax
    mov [last_tick],ax
    sti
    pop ax
    ret

; ReadKeys | Snapshot held keys and find new presses for this frame.
; Inputs: ISR key table. Outputs: frame_keys and pressed. Registers: none.
ReadKeys:
    SAVE
    push es
    push ds
    pop es
    cld
    mov si,keys
    mov di,frame_keys
    mov cx,64
    cli
    rep movsw
    mov dl,[jump_latched]
    mov byte [jump_latched],0
    sti
    xor bx,bx
.next:
    mov al,[frame_keys+bx]
    mov ah,[previous_keys+bx]
    mov [previous_keys+bx],al
    xor ah,al
    and al,ah
    mov [pressed+bx],al
    inc bx
    cmp bx,128
    jb .next
    or [pressed+KEY_SPACE],dl
    pop es
    BACK

; ResetMap | Restore the mutable tile map from the level template.
; Inputs: original_map. Outputs: working_map. Registers: none.
ResetMap:
    SAVE
    push es
    push ds
    pop es
    mov si,original_map
    mov di,working_map
    mov cx,MAP_SIZE
    cld
    rep movsb
    pop es
    BACK

; ResetLevel | Reset position, form, timer, map and actors for a life.
; Inputs: level template. Outputs: level state. Registers: none.
ResetLevel:
    SAVE
    push es
    call ResetMap
    push ds
    pop es
    mov di,hero
    xor ax,ax
    mov cx,9*A_SIZE/2
    cld
    rep stosw
    mov word [hero+A_X],32
    mov word [hero+A_Y],160
    mov word [hero+A_H],16
    mov word [hero+A_W],12
    mov byte [hero+A_GROUND],1
    mov byte [hp],1
    mov word [camera],0
    mov word [seconds],300
    mov word [clock_fraction],0
    mov byte [invulnerable],0
    mov byte [stomp_chain],0
    mov byte [left_facing],0
    mov byte [coin_pop_frames],0
    mov byte [jump_buffer],0
    mov byte [jump_grace],0
    mov byte [jump_min_hold],0
    mov si,enemy_start
    mov bx,actors
    mov cx,6
.enemy:
    lodsw
    mov [bx+A_X],ax
    lodsw
    mov [bx+A_KIND],al
    mov word [bx+A_Y],160
    mov word [bx+A_H],16
    mov word [bx+A_W],16
    mov word [bx+A_VX],-80
    cmp al,KOOPA
    jne .go
    mov word [bx+A_VX],-120
.go:
    mov byte [bx+A_STATE],WALK
    add bx,A_SIZE
    loop .enemy
    mov byte [state],PLAY
    pop es
    BACK

; NewGame | Restore score, coins and starting lives, then reset the level.
; Inputs: none. Outputs: new game state. Registers: none.
NewGame:
    mov word [score_low],0
    mov word [score_high],0
    mov word [coins],0
    mov word [lives],3
    call ResetLevel
    ret

; GetTile | Convert world pixel coordinates to a map entry.
; Stack: x, y. Returns: AL tile, DX map offset or FFFFh. Changes: AX, DX.
GetTile:
    push bp
    mov bp,sp
    push bx
    push cx
    mov dx,0FFFFh
    xor ax,ax
    mov bx,[bp+4]
    cmp bx,MAP_W*16
    jae .done
    mov ax,[bp+6]
    cmp ax,MAP_H*16
    jae .outside
    mov cl,4
    shr bx,cl
    shr ax,cl
    mov dx,MAP_W
    mul dx
    add bx,ax
    mov dx,bx
    xor ax,ax
    mov al,[working_map+bx]
    jmp .done
.outside:
    xor ax,ax
.done:
    pop cx
    pop bx
    pop bp
    ret

; IsSolid | Test whether a pixel is inside solid level geometry.
; Stack: x, y. Returns: AX (0 or 1). Changes: AX.
IsSolid:
    push bp
    mov bp,sp
    push dx
    push word [bp+6]
    push word [bp+4]
    call GetTile
    add sp,4
    cmp al,1
    jb .empty
    cmp al,10
    ja .empty
    mov ax,1
    jmp .done
.empty:
    xor ax,ax
.done:
    pop dx
    pop bp
    ret

; MoveActor | Integrate signed 8.8 velocity one axis at a time.
; Stack: actor address, minimum x. Outputs: actor motion and contact fields.
; Registers: none. The leading edge is checked one pixel at a time.
MoveActor:
    SAVE
    sub sp,4
    mov si,[bp+4]
    mov byte [si+A_GROUND],0
    mov byte [si+A_WALL],0
    mov word [si+A_HIT],0FFFFh
    mov ax,[si+A_VX]
    add al,[si+A_FX]
    adc ah,0
    mov [si+A_FX],al
    mov al,ah
    cbw
    mov [bp-14],ax              ; Whole pixels left to move on this axis
.x_step:
    cmp word [bp-14],0
    je .vertical
    mov bx,[si+A_X]
    mov dx,bx
    js .left
    inc bx
    mov dx,bx
    add dx,[si+A_W]
    dec dx
    jmp .x_bounds
.left:
    dec bx
    mov dx,bx
.x_bounds:
    cmp bx,[bp+6]
    jl .wall
    cmp bx,RIGHT_EDGE
    jg .wall
    mov [bp-16],bx
    mov di,[si+A_Y]
    sub di,[si+A_H]
    mov cx,di
    add cx,[si+A_H]
.x_sample:
    push di
    push dx
    call IsSolid
    add sp,4
    or ax,ax
    jnz .wall
    add di,8
    cmp di,cx
    jl .x_sample
    dec cx
    push cx
    push dx
    call IsSolid
    add sp,4
    or ax,ax
    jnz .wall
    mov bx,[bp-16]
    mov [si+A_X],bx
    cmp word [bp-14],0
    jl .x_left
    dec word [bp-14]
    jmp .x_step
.x_left:
    inc word [bp-14]
    jmp .x_step
.wall:
    mov byte [si+A_FX],0
    mov byte [si+A_WALL],1
.vertical:
    mov ax,[si+A_VY]
    add al,[si+A_FY]
    adc ah,0
    mov [si+A_FY],al
    mov al,ah
    cbw
    mov [bp-14],ax
.y_step:
    mov bx,[si+A_Y]
    cmp word [bp-14],0
    jg .down
    jl .up
    cmp word [si+A_VY],0        ; Keep support when the fractional step is zero
    jl .done
    mov dx,bx
    jmp .y_sample
.down:
    mov dx,bx
    inc bx
    jmp .y_sample
.up:
    dec bx
    mov dx,bx
    sub dx,[si+A_H]
.y_sample:
    mov [bp-16],bx
    mov di,[si+A_X]
    push dx
    push di
    call IsSolid
    add sp,4
    or ax,ax
    jnz .y_contact
    add di,[si+A_W]
    dec di
    push dx
    push di
    call IsSolid
    add sp,4
    or ax,ax
    jnz .y_contact
    mov bx,[bp-16]
    mov [si+A_Y],bx
    cmp word [bp-14],0
    je .done
    jl .y_up
    dec word [bp-14]
    jmp .y_step
.y_up:
    inc word [bp-14]
    jmp .y_step
.y_contact:
    mov byte [si+A_FY],0
    mov word [si+A_VY],0
    cmp word [bp-14],0
    jl .head
    mov byte [si+A_GROUND],1
    jmp .done
.head:
    mov ax,[si+A_W]
    shr ax,1
    add ax,[si+A_X]
    push dx
    push ax
    call GetTile
    add sp,4
    mov [si+A_HIT],dx
.done:
    add sp,4
    BACK

; ApplyGravity | Increase an actor's fall speed up to the signed limit.
; Stack: actor address. Outputs: actor vertical speed. Registers: none.
ApplyGravity:
    push bp
    mov bp,sp
    push bx
    mov bx,[bp+4]
    add word [bx+A_VY],GRAVITY
    cmp word [bx+A_VY],MAX_FALL
    jle .done
    mov word [bx+A_VY],MAX_FALL
.done:
    pop bx
    pop bp
    ret

; MoveHero | Apply controls, gravity and world collision.
; Inputs: frame keys, hero and camera. Outputs: hero motion. Registers: none.
MoveHero:
    SAVE
    mov ax,[hero+A_Y]
    mov [previous_feet],ax
    mov dx,[hero+A_VX]
    mov cx,510
    cmp byte [frame_keys+KEY_SHIFT],0
    je .direction
    mov cx,890
.direction:
    cmp byte [frame_keys+KEY_RIGHT],0
    je .check_left
    cmp byte [frame_keys+KEY_LEFT],0
    jne .friction
    mov byte [left_facing],0
    add dx,25
    cmp dx,0
    jge .limit
    add dx,17
    jmp .limit
.check_left:
    cmp byte [frame_keys+KEY_LEFT],0
    je .friction
    mov byte [left_facing],1
    sub dx,25
    cmp dx,0
    jle .limit
    sub dx,17
    jmp .limit
.friction:
    cmp dx,0
    je .limit
    jl .slow_left
    sub dx,16
    jge .limit
    xor dx,dx
    jmp .limit
.slow_left:
    add dx,16
    jle .limit
    xor dx,dx
.limit:
    cmp dx,cx
    jle .limit_left
    mov dx,cx
.limit_left:
    neg cx
    cmp dx,cx
    jge .store
    mov dx,cx
.store:
    mov [hero+A_VX],dx
    ; Buffer a press near landing and allow a brief jump after stepping off a ledge.
    cmp byte [pressed+KEY_SPACE],0
    je .check_support
    mov byte [jump_buffer],6
.check_support:
    cmp byte [hero+A_GROUND],0
    je .try_jump
    mov byte [jump_grace],4
.try_jump:
    cmp byte [jump_buffer],0
    je .age_grace
    dec byte [jump_buffer]
    cmp byte [jump_grace],0
    je .release_check
    mov byte [jump_buffer],0
    mov byte [jump_grace],0
    mov byte [jump_min_hold],5
    mov byte [hero+A_FY],0
    mov word [hero+A_VY],JUMP_SPEED
    jmp .release_check
.age_grace:
    cmp byte [jump_grace],0
    je .release_check
    dec byte [jump_grace]
.release_check:
    cmp byte [jump_min_hold],0
    je .cut
    dec byte [jump_min_hold]
    jmp .fall
.cut:
    cmp byte [frame_keys+KEY_SPACE],0
    jne .fall
    cmp word [hero+A_VY],JUMP_CUT
    jge .fall
    mov word [hero+A_VY],JUMP_CUT
.fall:
    PASS hero
    call ApplyGravity
    add sp,2
    push word [camera]
    PASS hero
    call MoveActor
    add sp,4
    cmp byte [hero+A_WALL],0
    je .landing
    mov word [hero+A_VX],0
.landing:
    cmp byte [hero+A_GROUND],0
    je .done
    mov byte [stomp_chain],0
.done:
    BACK

; UpdateCamera | Follow the hero rightward and clamp at the end.
; Inputs: hero and camera. Outputs: camera. Registers: none.
UpdateCamera:
    push ax
    mov ax,[hero+A_X]
    sub ax,160
    cmp ax,[camera]
    jle .done
    cmp ax,CAMERA_END
    jle .store
    mov ax,CAMERA_END
.store:
    mov [camera],ax
.done:
    pop ax
    ret

; Overlap | Compare two actor hitboxes, excluding touching edges.
; Stack: first actor, second actor. Returns AX=1 for overlap, otherwise 0.
; Registers changed: AX.
Overlap:
    push bp
    mov bp,sp
    push si
    push di
    mov si,[bp+4]
    mov di,[bp+6]
    mov ax,[si+A_X]
    add ax,[si+A_W]
    cmp ax,[di+A_X]
    jle .no
    mov ax,[di+A_X]
    add ax,[di+A_W]
    cmp ax,[si+A_X]
    jle .no
    mov ax,[si+A_Y]
    sub ax,[si+A_H]
    cmp ax,[di+A_Y]
    jge .no
    mov ax,[di+A_Y]
    sub ax,[di+A_H]
    cmp ax,[si+A_Y]
    jge .no
    mov ax,1
    jmp .done
.no:
    xor ax,ax
.done:
    pop di
    pop si
    pop bp
    ret

; MoveEnemies | Activate, move, turn and retire enemy and mushroom records.
; Inputs: actor table and camera. Outputs: actor motion. Registers: none.
MoveEnemies:
    SAVE
    mov si,actors
.next:
    mov al,[si+A_STATE]
    cmp al,OFF
    je .advance
    mov ax,[si+A_X]
    sub ax,[camera]
    cmp ax,336
    jge .advance
    cmp ax,-32
    jl .remove
    cmp byte [si+A_KIND],MUSHROOM
    jne .check_state
    cmp ax,-16
    jle .remove
.check_state:
    cmp byte [si+A_STATE],FLAT
    jne .motion
    dec word [si+A_TIMER]
    jz .remove
    jmp .advance
.motion:
    cmp word [si+A_TIMER],0
    je .ledge
    dec word [si+A_TIMER]
.ledge:
    cmp byte [si+A_KIND],KOOPA
    jne .move
    cmp byte [si+A_STATE],WALK
    jne .move
    cmp byte [si+A_GROUND],0
    je .move
    mov bx,[si+A_X]
    dec bx
    cmp word [si+A_VX],0
    jl .support
    add bx,17
.support:
    push word [si+A_Y]
    push bx
    call IsSolid
    add sp,4
    or ax,ax
    jnz .move
    neg word [si+A_VX]
.move:
    push si
    call ApplyGravity
    add sp,2
    xor ax,ax
    push ax
    push si
    call MoveActor
    add sp,4
    cmp word [si+A_Y],208
    jge .remove
    cmp byte [si+A_WALL],0
    je .advance
    neg word [si+A_VX]
    jmp .advance
.remove:
    mov byte [si+A_STATE],OFF
.advance:
    add si,A_SIZE
    cmp si,actors+8*A_SIZE
    jb .next
    BACK

; AddScore | Add points with a carry and clamp the two-word total.
; Stack: points. Outputs: score. Registers: none.
AddScore:
    push bp
    mov bp,sp
    push ax
    mov ax,[bp+4]
    add [score_low],ax
    adc word [score_high],0
    cmp word [score_high],0Fh
    jb .done
    ja .cap
    cmp word [score_low],423Fh
    jbe .done
.cap:
    mov word [score_high],0Fh
    mov word [score_low],423Fh
.done:
    pop ax
    pop bp
    ret

; AddLife | Award one life up to 99.
; Inputs: lives. Outputs: lives. Registers: none.
AddLife:
    cmp word [lives],99
    jae .done
    inc word [lives]
.done:
    ret

; AddCoin | Award coin points and handle the 100-coin rollover.
; Inputs: coins. Outputs: coins, score and lives. Registers: none.
AddCoin:
    push ax
    PASS 200
    call AddScore
    add sp,2
    inc word [coins]
    cmp word [coins],100
    jb .done
    mov word [coins],0
    call AddLife
.done:
    pop ax
    ret

; InteractTiles | Apply the head contact and collect coins/flag on overlap.
; Inputs: hero geometry and working map. Outputs: items, points, game state.
; Registers: none.
InteractTiles:
    SAVE
    mov bx,[hero+A_HIT]
    cmp bx,0FFFFh
    je .overlap_tiles
    mov al,[working_map+bx]
    cmp al,3
    je .coin_block
    cmp al,4
    je .mushroom_block
    cmp al,2
    jne .overlap_tiles
    cmp byte [hp],2
    jne .overlap_tiles
    mov byte [working_map+bx],0
    PASS 50
    call AddScore
    add sp,2
    jmp .overlap_tiles
.coin_block:
    mov byte [working_map+bx],5
    mov ax,bx
    xor dx,dx
    mov cx,MAP_W
    div cx
    mov cl,4
    shl ax,cl
    shl dx,cl
    sub ax,14
    mov [coin_pop_y],ax
    mov [coin_pop_x],dx
    mov byte [coin_pop_frames],18
    call AddCoin
    jmp .overlap_tiles
.mushroom_block:
    mov si,actors+6*A_SIZE
    cmp byte [si+A_STATE],OFF
    je .spawn
    add si,A_SIZE
.spawn:
    mov byte [working_map+bx],5
    mov ax,bx
    xor dx,dx
    mov cx,MAP_W
    div cx
    mov cl,4
    shl ax,cl
    shl dx,cl
    mov [si+A_X],dx
    mov [si+A_Y],ax
    mov word [si+A_VX],160
    mov word [si+A_VY],0
    mov word [si+A_FX],0
    mov word [si+A_H],16
    mov word [si+A_W],16
    mov byte [si+A_KIND],MUSHROOM
    mov byte [si+A_STATE],WALK
.overlap_tiles:
    mov si,[hero+A_Y]
    sub si,[hero+A_H]
    and si,0FFF0h
.row:
    cmp si,[hero+A_Y]
    jge .done
    mov di,[hero+A_X]
    and di,0FFF0h
    mov cx,[hero+A_X]
    add cx,[hero+A_W]
.column:
    push si
    push di
    call GetTile
    add sp,4
    cmp al,11
    jne .flag
    mov bx,dx
    mov byte [working_map+bx],0
    call AddCoin
.flag:
    cmp al,12
    je .pole
    cmp al,13
    jne .next_tile
.pole:
    push di
    call TouchFlag
    add sp,2
    jmp .done
.next_tile:
    add di,16
    cmp di,cx
    jl .column
    add si,16
    jmp .row
.done:
    BACK

; InteractEnemies | Resolve shell impacts, hero stomps, pickups and damage.
; Inputs: hero and actor table. Outputs: combat state and score. Registers: none.
InteractEnemies:
    SAVE
    mov si,actors
.shell_pair:
    cmp byte [si+A_STATE],SLIDE
    jne .shell_next
    mov di,actors
.shell_target:
    cmp si,di
    je .target_next
    cmp byte [di+A_STATE],WALK
    jne .target_next
    push di
    push si
    call Overlap
    add sp,4
    or ax,ax
    jz .target_next
    mov byte [di+A_STATE],OFF
    PASS 500
    call AddScore
    add sp,2
.target_next:
    add di,A_SIZE
    cmp di,actors+6*A_SIZE
    jb .shell_target
.shell_next:
    add si,A_SIZE
    cmp si,actors+6*A_SIZE
    jb .shell_pair

    ; Walking enemies reverse when approaching another walking enemy.
    mov si,actors
.walk_pair:
    cmp byte [si+A_STATE],WALK
    jne .walk_next
    mov di,si
    add di,A_SIZE
.walk_target:
    cmp di,actors+6*A_SIZE
    jae .walk_next
    cmp byte [di+A_STATE],WALK
    jne .walk_target_next
    push di
    push si
    call Overlap
    add sp,4
    or ax,ax
    jz .walk_target_next
    mov ax,[si+A_VX]
    cmp ax,[di+A_VX]
    je .walk_target_next
    mov bx,[si+A_X]
    cmp bx,[di+A_X]
    jg .right_actor
    cmp ax,[di+A_VX]
    jle .walk_target_next
    jmp .turn_pair
.right_actor:
    cmp ax,[di+A_VX]
    jge .walk_target_next
.turn_pair:
    neg word [si+A_VX]
    neg word [di+A_VX]
.walk_target_next:
    add di,A_SIZE
    jmp .walk_target
.walk_next:
    add si,A_SIZE
    cmp si,actors+6*A_SIZE
    jb .walk_pair

    mov si,actors
.hero_contact:
    mov bl,[si+A_STATE]
    cmp bl,OFF
    je .hero_next
    cmp bl,FLAT
    je .hero_next
    push si
    PASS hero
    call Overlap
    add sp,4
    or ax,ax
    jz .hero_next
    cmp byte [si+A_KIND],MUSHROOM
    je .mushroom
    cmp bl,SHELL
    je .kick
    cmp bl,SLIDE
    jne .stomp_test
    cmp word [si+A_TIMER],0
    jne .hero_next
.stomp_test:
    cmp word [hero+A_VY],0
    jle .hurt
    mov ax,[si+A_Y]
    sub ax,8
    cmp [previous_feet],ax
    jg .hurt
    mov ax,[si+A_Y]
    sub ax,16
    mov [hero+A_Y],ax
    mov byte [hero+A_FY],0
    mov word [hero+A_VY],-625
    cmp byte [frame_keys+KEY_SPACE],0
    je .chain
    mov word [hero+A_VY],-940
.chain:
    xor bh,bh
    mov bl,[stomp_chain]
    cmp bl,10
    jae .chain_life
    inc byte [stomp_chain]
    shl bx,1
    push word [stomp_points+bx]
    call AddScore
    add sp,2
    jmp .stomp_result
.chain_life:
    call AddLife
.stomp_result:
    mov word [si+A_VX],0
    cmp byte [si+A_KIND],GOOMBA
    jne .stop_shell
    mov byte [si+A_STATE],FLAT
    mov word [si+A_TIMER],29
    jmp .done
.stop_shell:
    mov byte [si+A_STATE],SHELL
    jmp .done
.hurt:
    cmp byte [invulnerable],0
    jne .hero_next
    cmp byte [hp],2
    jne .dead
    mov byte [hp],1
    mov word [hero+A_H],16
    mov byte [invulnerable],59
    jmp .hero_next
.dead:
    call BeginDeath
    jmp .done
.kick:
    mov byte [si+A_STATE],SLIDE
    mov word [si+A_TIMER],13
    mov word [si+A_VX],1280
    mov ax,[hero+A_X]
    cmp ax,[si+A_X]
    jle .kick_points
    neg word [si+A_VX]
.kick_points:
    PASS 400
    call AddScore
    add sp,2
    jmp .hero_next
.mushroom:
    mov byte [si+A_STATE],OFF
    mov byte [hp],2
    mov word [hero+A_H],32
    PASS 1000
    call AddScore
    add sp,2
.hero_next:
    add si,A_SIZE
    cmp si,actors+8*A_SIZE
    jae .done
    jmp .hero_contact
.done:
    BACK

; TitleStep | Handle the title menu selection.
; Inputs: pressed keys. Outputs: menu choice or game state. Registers: none.
TitleStep:
    cmp byte [pressed+KEY_ESC],0
    jne .exit
    cmp byte [pressed+KEY_UP],0
    je .down
    mov byte [menu_choice],0
.down:
    cmp byte [pressed+KEY_DOWN],0
    je .enter
    mov byte [menu_choice],1
.enter:
    cmp byte [pressed+KEY_ENTER],0
    je .done
    cmp byte [menu_choice],0
    jne .exit
    call NewGame
.done:
    ret
.exit:
    mov byte [state],EXIT
    ret

; PlayStep | Run one game update, using BIOS PIT ticks for the clock.
; Inputs: pressed keys and level state. Outputs: next frame. Registers: none.
PlayStep:
    cmp byte [pressed+KEY_ESC],0
    jne ReturnTitle
    cmp byte [pressed+KEY_P],0
    je .update
    mov byte [state],PAUSED_STATE
    ret
.update:
    cmp byte [coin_pop_frames],0
    je .move_hero
    dec byte [coin_pop_frames]
    dec word [coin_pop_y]
.move_hero:
    call MoveHero
    call MoveEnemies
    call InteractEnemies
    cmp byte [state],PLAY
    jne .done
    cmp byte [invulnerable],0
    je .clock
    dec byte [invulnerable]
.clock:
    ; 1,193,182 PIT cycles per second / 40,960 cycles per frame is 29.13 Hz.
    push cx
    mov cx,[frame_ticks]
.tick:
    add word [clock_fraction],1000
    cmp word [clock_fraction],29131
    jb .next_tick
    sub word [clock_fraction],29131
    dec word [seconds]
    jz .clock_death
.next_tick:
    loop .tick
    pop cx
.pit:
    push ax
    mov ax,[hero+A_Y]
    sub ax,[hero+A_H]
    cmp ax,192
    pop ax
    jl .tiles
    call BeginDeath
    mov word [hero+A_VY],MAX_FALL
    ret
.clock_death:
    pop cx
    call BeginDeath
    ret
.tiles:
    call InteractTiles
    call UpdateCamera
.done:
    ret

; PauseStep | Keep the world frozen, resume or return to title.
; Inputs: pressed keys. Outputs: state. Registers: none.
PauseStep:
    cmp byte [pressed+KEY_ESC],0
    jne ReturnTitle
    cmp byte [pressed+KEY_P],0
    je .done
    mov byte [state],PLAY
.done:
    ret

; EndStep | Return to title from either final screen.
; Inputs: pressed keys. Outputs: state. Registers: none.
EndStep:
    cmp byte [pressed+KEY_ENTER],0
    je ReturnTitle.done
ReturnTitle:
    mov byte [state],TITLE
    mov byte [menu_choice],0
.done:
    ret

; BeginDeath | Start the death hop and freeze normal updates.
; Inputs: none. Outputs: death state and hero vertical speed. Registers: none.
BeginDeath:
    mov byte [state],DYING
    mov word [state_timer],44
    mov word [hero+A_VY],-1320
    ret

; DyingStep | Move through scenery, then debit a life.
; Inputs: hero and elapsed frames. Outputs: next death frame/state. Registers: none.
DyingStep:
    push ax
    add word [hero+A_VY],GRAVITY
    mov ax,[hero+A_VY]
    mov al,ah
    cbw
    add [hero+A_Y],ax
    pop ax
    dec word [state_timer]
    jnz .done
    dec word [lives]
    jz .over
    mov byte [state],LIFE_LOST
    mov word [state_timer],58
.done:
    ret
.over:
    mov byte [state],GAME_OVER
    ret

; LifeLostStep | Hold the life counter, then restart the level.
; Inputs: frame countdown. Outputs: countdown and game state. Registers: none.
LifeLostStep:
    dec word [state_timer]
    jnz .done
    call ResetLevel
.done:
    ret

; TouchFlag | Snap to the pole and score by the height of the hero's feet.
; Stack: pole x. Outputs: hero position, score and state. Registers: none.
TouchFlag:
    SAVE
    mov ax,[bp+4]
    add ax,2
    mov [hero+A_X],ax
    mov bx,[hero+A_Y]
    mov cl,4
    shr bx,cl
    cmp bx,2
    jae .low
    mov bx,2
.low:
    cmp bx,8
    jbe .zone
    mov bx,8
.zone:
    sub bx,2
    shl bx,1
    push word [flag_points+bx]
    call AddScore
    add sp,2
    mov byte [state],WIN_SEQUENCE
    mov word [state_timer],58
    mov byte [invulnerable],0
    BACK

; WinStep | Slide down the pole, walk off, then add the time bonus.
; Inputs: state countdown. Outputs: hero motion, state and final score. Registers: none.
WinStep:
    SAVE
    cmp word [state_timer],29
    jbe .walk
    mov ax,144
    sub ax,[hero+A_Y]
    jle .count
    add ax,3
    shr ax,1
    shr ax,1
    add [hero+A_Y],ax
    jmp .count
.walk:
    mov word [hero+A_Y],144
    cmp word [hero+A_X],RIGHT_EDGE
    jae .count
    inc word [hero+A_X]
.count:
    dec word [state_timer]
    jnz .done
    mov ax,[seconds]
    mov bx,50
    mul bx
    mov [bonus],ax
    push ax
    call AddScore
    add sp,2
    mov byte [state],COMPLETE
.done:
    BACK

; PutPixel | Clip and plot one pixel in the current render segment.
; Stack: x, y, color. Input ES: render segment. Registers: none.
PutPixel:
    SAVE
    mov bx,[bp+4]
    cmp bx,SCREEN_W
    jae .done
    mov ax,[bp+6]
    cmp ax,SCREEN_H
    jae .done
    mov cl,6
    shl ax,cl
    mov di,ax
    shl ax,1
    shl ax,1
    add di,ax
    add di,bx
    mov ax,[bp+8]
    mov [es:di],al
.done:
    BACK

; FillRect | Clip a solid rectangle, then fill one row at a time.
; Stack: x, y, w, h, color. Input ES: render segment. Registers: none.
FillRect:
    SAVE
    mov bx,[bp+4]
    mov si,[bp+6]
    mov dx,bx
    add dx,[bp+8]
    mov ax,si
    add ax,[bp+10]
    cmp bx,0
    jge .right
    xor bx,bx
.right:
    cmp dx,SCREEN_W
    jle .top
    mov dx,SCREEN_W
.top:
    cmp si,0
    jge .bottom
    xor si,si
.bottom:
    cmp ax,SCREEN_H
    jle .size
    mov ax,SCREEN_H
.size:
    sub dx,bx
    jle .done
    sub ax,si
    jle .done
    mov cx,SCREEN_W
    xchg ax,si
    push dx
    mul cx
    pop dx
    add ax,bx
    mov di,ax
    mov ax,[bp+12]
    mov bx,SCREEN_W
    sub bx,dx
    cld
.row:
    mov cx,dx
    rep stosb
    add di,bx
    dec si
    jnz .row
.done:
    BACK

; DrawSprite | Draw a 16-pixel-wide sprite, with mirroring and edge clipping.
; Stack: x, y, bitmap address, flags (bit 0 mirror, bit 1 tall).
; Input ES: render segment. Zero pixels are transparent. Registers: none.
DrawSprite:
    SAVE
    sub sp,4
    mov si,[bp+8]
    mov bx,[bp+6]
    mov word [bp-14],16
    test word [bp+10],2
    jz .row
    mov word [bp-14],32
.row:
    cmp bx,SCREEN_H
    jae .skip
    mov ax,bx
    mov dx,SCREEN_W
    mul dx
    mov di,ax
    add di,[bp+4]
    mov ax,[bp+4]
    mov dx,1
    test word [bp+10],1
    jz .start_pixels
    add di,15
    add ax,15
    mov dx,-1
.start_pixels:
    mov cx,16
    mov [bp-16],bx
.pixel:
    mov bl,[si]
    inc si
    cmp ax,SCREEN_W
    jae .next_pixel
    or bl,bl
    jz .next_pixel
    mov [es:di],bl
.next_pixel:
    add ax,dx
    add di,dx
    loop .pixel
    mov bx,[bp-16]
    jmp .next_row
.skip:
    add si,16
.next_row:
    inc bx
    dec word [bp-14]
    jnz .row
    add sp,4
    BACK

; DrawTile | Look up a tile's art and draw it at a screen position.
; Stack: x, y, tile code. Input ES: render segment. Registers: none.
DrawTile:
    SAVE
    mov bx,[bp+8]
    or bx,bx
    jz .done
    cmp bx,10
    ja .transparent
    mov dx,[bp+4]
    cmp bx,8
    je .transparent
    cmp bx,9
    je .transparent
    cmp dx,SCREEN_W-16
    ja .transparent
    ; Fully visible solid tiles have no transparent pixels.
    shl bx,1
    mov si,[tile_art+bx]
    mov ax,[bp+6]
    mov cx,SCREEN_W
    mul cx
    add ax,[bp+4]
    mov di,ax
    mov dx,16
    cld
.row:
    mov cx,8
    rep movsw
    add di,SCREEN_W-16
    dec dx
    jnz .row
    jmp .done
.transparent:
    shl bx,1
    xor ax,ax
    push ax
    push word [tile_art+bx]
    push word [bp+6]
    push word [bp+4]
    call DrawSprite
    add sp,8
.done:
    BACK

; DrawMap | Draw 20 columns plus the right-hand partial column.
; Input: working map, camera, ES render segment. Registers: none.
DrawMap:
    SAVE
    sub sp,2
    mov ax,[camera]
    mov dx,ax
    and dx,15
    neg dx
    mov [bp-14],dx
    mov cl,4
    shr ax,cl
    mov si,ax
    add si,MAP_W
    xor di,di
    add di,16
.row:
    mov bx,si
    mov dx,[bp-14]
    mov cx,21
.column:
    xor ah,ah
    mov al,[working_map+bx]
    push ax
    push di
    push dx
    call DrawTile
    add sp,6
    inc bx
    add dx,16
    cmp dx,SCREEN_W
    jge .next_row
    loop .column
.next_row:
    add si,MAP_W
    add di,16
    cmp di,192
    jb .row
    add sp,2
    BACK

; DrawActors | Choose poses and draw visible actors relative to the camera.
; Inputs: actor table, hero, camera, ES render segment. Registers: none.
DrawActors:
    SAVE
    cmp byte [coin_pop_frames],0
    je .start_actors
    mov cx,[coin_pop_x]
    sub cx,[camera]
    xor ax,ax
    push ax
    PASS coin_art
    push word [coin_pop_y]
    push cx
    call DrawSprite
    add sp,8
.start_actors:
    mov si,actors
.actor:
    mov al,[si+A_STATE]
    test al,al
    jz .advance
    mov cx,[si+A_X]
    sub cx,[camera]
    cmp cx,-16
    jle .advance
    cmp cx,SCREEN_W
    jge .advance
    mov bx,beetle_art
    cmp byte [si+A_KIND],MUSHROOM
    jne .enemy
    mov bx,mushroom_art
    jmp .art
.enemy:
    cmp al,FLAT
    jne .koopa
    mov bx,flat_art
    jmp .art
.koopa:
    cmp byte [si+A_KIND],KOOPA
    jne .art
    mov bx,turtle_art
    cmp al,SHELL
    jb .art
    mov bx,shell_art
.art:
    xor ax,ax
    cmp word [si+A_VX],0
    jl .draw
    inc ax
.draw:
    mov dx,[si+A_Y]
    sub dx,16
    push ax
    push bx
    push dx
    push cx
    call DrawSprite
    add sp,8
.advance:
    add si,A_SIZE
    cmp si,actors+8*A_SIZE
    jb .actor
    cmp byte [invulnerable],0
    je .hero
    test word [last_tick],1
    jnz .done
.hero:
    xor ax,ax
    mov al,[left_facing]
    xor si,si
    cmp byte [state],DYING
    je .air
    cmp byte [hero+A_GROUND],0
    je .air
    cmp word [hero+A_VX],0
    je .form
    test word [last_tick],4
    jz .form
    mov si,2
    jmp .form
.air:
    mov si,4
.form:
    cmp byte [hp],2
    jne .hero_draw
    add si,6
    or al,2
.hero_draw:
    mov bx,[hero_art+si]
    mov cx,[hero+A_X]
    sub cx,[camera]
    sub cx,2
    mov dx,[hero+A_Y]
    sub dx,[hero+A_H]
    push ax
    push bx
    push dx
    push cx
    call DrawSprite
    add sp,8
.done:
    BACK

; RECT and TEXT are drawing-call shorthand. Both leave the stack balanced.
%macro RECT 5
    PASS %5
    PASS %4
    PASS %3
    PASS %2
    PASS %1
    call FillRect
    add sp,10
%endmacro
%macro TEXT 4
    PASS %4
    PASS %3
    PASS %2
    PASS %1
    call DrawText
    add sp,8
%endmacro

; DrawText | Paint a zero-terminated text string using 5-by-7 glyphs.
; Stack: x, y, string address, color. Input ES: buffer. Registers: none.
DrawText:
    SAVE
    sub sp,2
    mov si,[bp+8]
    mov bx,[bp+4]
    cld
.character:
    lodsb
    test al,al
    jz .done
    sub al,32
    cmp al,58
    ja .advance
    mov dl,7
    mul dl
    mov di,font+0
    add di,ax
    mov [bp-14],si
    mov si,[bp+6]
.row:
    mov dl,[di]
    mov cx,5
    mov ax,bx
.pixel:
    test dl,16
    jz .skip
    push word [bp+10]
    push si
    push ax
    call PutPixel
    add sp,6
.skip:
    shl dl,1
    inc ax
    loop .pixel
    inc si
    inc di
    mov ax,si
    sub ax,[bp+6]
    cmp ax,7
    jb .row
    mov si,[bp-14]
.advance:
    add bx,6
    jmp .character
.done:
    add sp,2
    BACK

; FormatNumber | Fill a fixed-length decimal field by dividing high and low
; words by 10 in succession. Stack: low, high, destination, digit count.
; Outputs: ASCII digits at destination. Registers: none.
FormatNumber:
    SAVE
    mov bx,10
    mov cx,[bp+10]
    mov di,[bp+8]
    add di,cx
    mov si,[bp+4]
    mov ax,[bp+6]
.digit:
    xor dx,dx
    div bx
    xchg ax,si
    div bx
    xchg ax,si
    add dl,'0'
    dec di
    mov [di],dl
    loop .digit
    BACK

; UpdateLabels | Convert game counters into their display strings.
; Inputs: HUD counters. Outputs: text fields. Registers: none.
UpdateLabels:
    push ax
    PASS 6
    PASS score_digits
    push word [score_high]
    push word [score_low]
    call FormatNumber
    add sp,8
    PASS 2
    PASS coin_digits
    xor ax,ax
    push ax
    push word [coins]
    call FormatNumber
    add sp,8
    PASS 3
    PASS time_digits
    xor ax,ax
    push ax
    push word [seconds]
    call FormatNumber
    add sp,8
    PASS 2
    PASS life_digits
    xor ax,ax
    push ax
    push word [lives]
    call FormatNumber
    add sp,8
    PASS 5
    PASS bonus_digits
    xor ax,ax
    push ax
    push word [bonus]
    call FormatNumber
    add sp,8
    mov byte [health_text+1],'@'
    cmp byte [hp],2
    jne .done
    mov byte [health_text+1],'*'
.done:
    pop ax
    ret

; DrawHUD | Paint the fixed HUD over the playfield.
; Inputs: formatted text, ES buffer. Registers: none.
DrawHUD:
    push ax
    RECT 0,0,320,16,INK
    TEXT 5,4,score_text,WHITE
    TEXT 84,4,coin_text,GOLD
    TEXT 137,4,world_text,WHITE
    TEXT 199,4,time_text,WHITE
    TEXT 252,4,life_text,WHITE
    TEXT 300,4,health_text,12
    RECT 0,192,320,8,0
    pop ax
    ret

; DrawPanel | Paint an outlined panel over the current background.
; Input ES: render segment. Registers: none.
DrawPanel:
    push ax
    RECT 55,53,210,99,INK
    RECT 58,56,204,93,3
    RECT 61,59,198,87,INK
    pop ax
    ret

; DrawFrame | Clear the buffer, render the current state and present it.
; Inputs: state, scene and buffer segment. Outputs: VGA image. Registers: none.
DrawFrame:
    SAVE
    push ds
    push es
    mov es,[buffer_seg]
    xor di,di
    mov al,SKY
    mov ah,al
    mov cx,32000
    cld
    rep stosw
    call UpdateLabels
    cmp byte [state],TITLE
    je .title
    cmp byte [state],LIFE_LOST
    je .lost
    cmp byte [state],COMPLETE
    je .complete
    cmp byte [state],GAME_OVER
    je .over
    call DrawMap
    call DrawActors
    call DrawHUD
    cmp byte [state],PAUSED_STATE
    jne .present
    call DrawPanel
    TEXT 142,87,pause_text,GOLD
    TEXT 100,110,pause_hint,WHITE
    jmp .present
.title:
    call DrawMap
    call DrawPanel
    TEXT 97,66,game_title,GOLD
    TEXT 88,79,game_subtitle,WHITE
    TEXT 110,98,start_text,WHITE
    TEXT 110,111,exit_text,WHITE
    cmp byte [menu_choice],0
    jne .exit_selected
    TEXT 96,98,select_text,GOLD
    jmp .title_hint
.exit_selected:
    TEXT 96,111,select_text,GOLD
.title_hint:
    TEXT 72,130,controls_text,WHITE
    jmp .present
.lost:
    call DrawPanel
    TEXT 94,76,world_text,GOLD
    TEXT 112,99,life_text,WHITE
    xor ax,ax
    push ax
    PASS small_stand_art
    PASS 94
    PASS 89
    call DrawSprite
    add sp,8
    jmp .present
.complete:
    call DrawPanel
    TEXT 94,62,win_text,GOLD
    TEXT 94,75,score_text,WHITE
    TEXT 94,87,coin_text,WHITE
    TEXT 168,87,time_text,WHITE
    TEXT 94,100,bonus_text,GOLD
    TEXT 94,126,return_text,WHITE
    jmp .present
.over:
    call DrawPanel
    TEXT 94,73,over_text,GOLD
    TEXT 94,97,score_text,WHITE
    TEXT 94,122,return_text,WHITE
.present:
    mov ds,[buffer_seg]
    mov ax,0A000h
    mov es,ax
    xor si,si
    xor di,di
    mov cx,32000
    cld
    rep movsw
    pop es
    pop ds
    BACK

score_text db 'SCORE '
score_digits db '000000',0
coin_text db 'COIN X'
coin_digits db '00',0
world_text db 'WORLD 1-1',0
time_text db 'TIME '
time_digits db '000',0
life_text db 'L X'
life_digits db '03',0
health_text db '*@',0
bonus_text db 'TIME BONUS '
bonus_digits db '00000',0
pause_text db 'PAUSED',0
pause_hint db 'P RESUME   ESC TITLE',0
game_title db 'COPPER COURIER',0
game_subtitle db '16-BIT PLATFORM ENGINE',0
start_text db 'START GAME',0
exit_text db 'EXIT',0
select_text db '>',0
controls_text db 'ARROWS MOVE  SPACE  SHIFT RUN',0
win_text db 'LEVEL COMPLETE',0
over_text db 'GAME OVER',0
return_text db 'ENTER FOR TITLE',0

%include "level.inc"
%include "art.inc"

align 2, db 0
stack_space times 1024 db 0
stack_top:
program_end:
