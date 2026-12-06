# Copper Courier

An original VGA side-scrolling platformer for the EL2003 COAL semester project. The program is a 16-bit DOS COM executable written in NASM. `cpu 8086` checks the instruction set during assembly.

## Build and run

From this directory on a machine with NASM:

```sh
nasm -f bin mario.asm -o MARIO.COM
```

If a DOS-compatible NASM is available inside DOS, `BUILD.BAT` runs the same command. The archive includes the already assembled executable. In DOSBox 0.74-3 or later:

```dos
mount c "/absolute/path/to/extracted/coal"
c:
mario
```

Use Up/Down and Enter in the title menu. Arrow keys move, Left Shift runs, Space jumps (hold for a higher jump), and P pauses or resumes. Escape returns to the title from play or pause and exits from the title. Enter returns to the title after a win or game over. A fresh game starts with three lives and zero score.

## Source layout

| File | Contents |
|---|---|
| `mario.asm` | Startup, hardware hooks, graphics routines, physics, scoring and game states |
| `level.inc` | Original 60-by-12 map kept as 12 lines of 60 byte values |
| `art.inc` | Indexed VGA tile/sprite bitmaps and 5-by-7 text glyphs |
| `BUILD.BAT` | DOS build command |
| `MARIO.COM` | Ready-to-run game |

## How it works

- **Chapters 1–5:** Register and memory operations, array indexing, conditional jumps, shifts, math and stack-based procedures. For example, `GetTile(x,y)` shifts each pixel coordinate right four times, multiplies the row by 60 and adds the column. Each routine that takes arguments receives word parameters on the stack, with the first parameter at `[bp+4]`. `SAVE`, `BACK` and `PASS` expand to ordinary register and stack instructions.
- **Chapters 6–7:** Screen memory and string instructions. VGA Mode 13h uses one byte per pixel. DOS first shrinks the program block around its code, data and private stack, then allocates 4,000 paragraphs (64,000 bytes) for the frame buffer. The game clears it with `rep stosw` and copies it to segment A000h with `rep movsw`. `ResetMap` restores the working map using `rep movsb`.
- **Chapters 8–9:** DOS vector calls install custom INT 09h and INT 08h handlers. The keyboard handler reads port 60h, maintains held-key bits and acknowledges the PIC. The timer uses a PIT divisor of 40,960 for approximately 29.13 frames per second. The IRQ0 handler uses a cycle accumulator to call the old handler at the original BIOS tick rate. Exit restores both vectors, the standard PIT rate, and the prior video mode, then releases the frame buffer.
- **Physics:** Velocities use signed 8.8 fixed point. Position splits each coordinate into a whole-pixel word and an eight-bit fraction to represent world x from 0 to 959. Tile contact is resolved one axis at a time. Speeds and jump constants are tuned for the game tick rate and the three-tile obstacles. A short Space tap is remembered between frames, and jump timing allows a brief window around landing and stepping off a ledge. The forward-only camera follows after x=160 and caps at x=640.
- **States:** The title selection starts a fresh game. Playing updates the world and camera. Paused freezes both. Dying runs a brief hop and fall. Life Lost shows remaining lives and resets the level while keeping score and coins. Win Sequence handles the flag slide and walk, then Complete displays the time bonus and final score. Game Over displays the final score after the last life. The two final screens return to the title.
- **Artwork:** The hero, tiles, enemies and other sprite designs are original to Copper Courier. No commercial game art is bundled.

## Verification

Built with NASM 2.16.01 with all warnings treated as errors. A DOSBox 0.74-3 smoke test started the game, moved the courier and exited back to DOS. An instruction-level emulator test exercised the keyboard/timer routines, pause, the three-tile pipe and pit, Koopa stomping and shell kills, mushroom pickup, camera clamping, life reset, flag scoring, timeout, and vector/video restoration. Several collision tests used controlled starting positions.
