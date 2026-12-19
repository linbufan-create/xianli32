# s3a1_make_adapt_asm.py -- generate the TLB-corrected variant of the frozen
# Batch 4B S2 self-test asm. The ONLY functional change is explicit page
# invalidation after each PTE/PDE modification performed while paging is on
# (x86 requires the OS to do this; the walk-only S2 candidate did not need
# it). Every expected value, label, sentinel and fault-log check is unchanged.
# The original sim/tests/batch4b_s2_main.asm is never modified.
import io, os
root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
src = os.path.join(root, 'sim', 'tests', 'batch4b_s2_main.asm')
dst = os.path.join(root, 'sim', 'tests', 'batch4b_s2_main_tlb.asm')
s = io.open(src, 'r', encoding='ascii').read()
n = 0

def rep(old, new):
    global s, n
    assert s.count(old) == 1, ('anchor count', s.count(old), old[:60])
    s = s.replace(old, new, 1)
    n += 1

# (A1) PF handler PTE repair: invalidate the VA whose PT1 PTE was just patched.
old = '''    mov ecx, [K_CTL_FIXVAL]
    mov [edx], ecx
.no_fix:
'''
new = '''    mov ecx, [K_CTL_FIXVAL]
    mov [edx], ecx
    ; ---- TLB adaptation: explicit invalidation after the PTE repair ----
    ; K_CTL_FIXADDR always points at a PT1 entry in this test:
    ; VA = 0x00400000 + ((FIXADDR - PT1_PA) / 4) * 0x1000.
    sub edx, PT1_PA
    shl edx, 10
    add edx, 0x00400000
    invlpg [edx]
.no_fix:
'''
rep(old, new)

# (A2) kern_ret_a changes PD[2] (affects both region B pages): CR3 reload.
old = '''    mov dword [PT2_PTE(1)], 0x0003F003
    mov dword [0x0003E000], 0x8E8E8E8E
'''
new = '''    mov dword [PT2_PTE(1)], 0x0003F003
    ; ---- TLB adaptation: PD[2] changed -> full flush via CR3 reload ----
    mov eax, cr3
    mov cr3, eax
    mov dword [0x0003E000], 0x8E8E8E8E
'''
rep(old, new)

# (A3) kern_ret_b remaps the user stack page (VA 0x00411xxx): INVLPG it.
old = '''    mov dword [PT1_PTE(I_STACK)], 0x00034005
    mov dword [0x00034EFC], 0xEEEE1111
'''
new = '''    mov dword [PT1_PTE(I_STACK)], 0x00034005
    ; ---- TLB adaptation: stack PTE changed -> invalidate 0x00411xxx ----
    mov eax, U_STACK_TOP
    invlpg [eax]
    mov dword [0x00034EFC], 0xEEEE1111
'''
rep(old, new)

# (A4) iret_outer_prepare rewrites PT1[0x1F], PT1[0x20] and PT1[I_STACK].
old = '''    ; User stack back on the COW page so user_e can pushfd.
    mov dword [PT1_PTE(I_STACK)], 0x0003C007
'''
new = '''    ; User stack back on the COW page so user_e can pushfd.
    mov dword [PT1_PTE(I_STACK)], 0x0003C007
    ; ---- TLB adaptation: invalidate the three rewritten PT1 pages ----
    mov eax, 0x0041F000
    invlpg [eax]
    mov eax, 0x00420000
    invlpg [eax]
    mov eax, U_STACK_TOP
    invlpg [eax]
'''
rep(old, new)

io.open(dst, 'w', encoding='ascii', newline='\n').write(s)
print('wrote', dst, 'edits', n)
