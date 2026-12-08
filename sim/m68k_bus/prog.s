	.text
	.org 0
	.long 0x00600400
	.long 0x00000008
start:
	moveq	#0,%d6
	moveq	#0,%d5
pass:
	lea	0x601000,%a0
	move.w	#0x3F,%d7
	move.w	%d5,%d0
wr:	move.w	%d0,(%a0)+
	addi.w	#0x1357,%d0
	eor.w	%d7,%d0
	dbra	%d7,wr
	lea	0x602000,%a1
	move.l	#0x12345678,(%a1)
	move.b	#0xAB,1(%a1)
	move.b	#0xCD,2(%a1)
	lea	0x601000,%a0
	move.w	#0x3F,%d7
	move.w	%d5,%d0
rd:	cmp.w	(%a0)+,%d0
	beq.s	ok
	addq.l	#1,%d6
ok:	addi.w	#0x1357,%d0
	eor.w	%d7,%d0
	dbra	%d7,rd
	cmpi.l	#0x12ABCD78,(%a1)
	beq.s	ok2
	addq.l	#1,%d6
ok2:
	| data bus test style: write, write the inverse elsewhere, read back at once
	lea	0x603000,%a2
	move.l	#0x00000001,%d1
dbt:	move.l	%d1,(%a2)
	move.l	%d1,%d2
	not.l	%d2
	move.l	%d2,8(%a2)
	move.l	(%a2),%d3
	cmp.l	%d1,%d3
	beq.s	ok3
	addq.l	#1,%d6
ok3:	lsl.l	#1,%d1
	bne.s	dbt
	addq.w	#1,%d5
	move.l	%d6,0x600000
	move.w	%d5,0x600010
	bra	pass
