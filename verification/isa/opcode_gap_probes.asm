; Independent NASM encoding probes for baseline gaps in decoder d87900b3.
; Not a DUT test image: only proves real assembler encodings for the audit.
; Assemble: nasm -f bin -l ... -o ... verification/isa/opcode_gap_probes.asm
bits 32

; Legacy BCD adjust (implemented decoder allowlist: none)
daa
das
aaa
aas

; Stack pointer / segment register forms
pusha
popa
push es
pop es
push cs
push ss
pop ss
push ds
pop ds

; Old 32-bit baseline instructions used by compilers/OS code
bound eax, [esi]
arpl bx, ax
insb
insw
insd
outsb
outsw
outsd
fwait
les eax, [esi]
lds eax, [esi]
enter 16, 0
leave
aam
aad
xlatb
db 0xd6                         ; SALC undocumented 8086-era opcode, listed separately

; x87 escape family (not necessarily required by an integer-only kernel profile)
fninit
fldz

; Loop/jcxz forms and LOCK prefix
loop $
loope $
loopne $
jecxz $
lock add dword [esi], eax
pause
icebp
call eax                        ; FF /2 near indirect CALL r/m32
jmp eax                         ; FF /4 near indirect JMP r/m32
call far [esi]                  ; FF /3 far indirect CALL m16:32
jmp far [esi]                   ; FF /5 far indirect JMP m16:32

; 0F system / descriptor / protection holes
sgdt [esi]
sidt [esi]
sldt bx
str bx
lldt bx
ltr bx
invlpg [esi]
lar eax, edx
lsl eax, edx
clts
invd
wbinvd
ud2
mov eax, cr2
mov cr2, eax
mov eax, cr3
mov cr3, eax
mov eax, dr0
mov dr0, eax

; 0F system management / serializing / counter instructions
wrmsr
rdtsc
rdmsr
rdpmc
sysenter
sysexit
cpuid

; P6 CMOVcc family (example representative)
cmovz eax, ebx

; FS/GS push/pop and far pointer segment loads
push fs
pop fs
push gs
pop gs
lss esp, [esi]
lfs esp, [esi]
lgs esp, [esi]

; Atomic read-modify-write (currently not implemented; planned M3)
xadd [esi], al
xadd [esi], eax
cmpxchg [esi], al
cmpxchg [esi], eax
cmpxchg8b qword [esi]

; MMX/SSE representative only (deliberately outside current integer profile)
emms
movaps xmm0, xmm1
addps xmm0, xmm1
movd mm0, eax
