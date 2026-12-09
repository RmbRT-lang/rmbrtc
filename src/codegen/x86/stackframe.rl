/// Bloom for looking through the stackframe to track allocations.
/// Allocates at U8 granularity in constant time, leading to smaller code and faster allocation.
::rlc::codegen::x86 U8StackFrame {
	Size: U4; // current tip.
	PeakUsed: U4;    // max capacity.
	WordsFreeBloom: U8; // indicates any entries in WordsFree that have at least one free bit.
	WordsFree: U8[64+ (/Dummy/) 1]; // Indexed by Bloom

	// Constant-time, branch-less allocating of stack space.
	/// NOTE: We might want a FIRST1BITPOS that returns both the bit mask and its position. And a BT / BTC / BTR / BTS instruction that would pair nicely with FIRST1POS.
	// DIRTY: re-check, especially regarding dependence on FIRST1POS etc. handling 0-inputs.
	alloc_8() U4 --
	{
		ASSERT(WordsFreeBloom); // This supports up to 64*64 = 4Ki entries, but no more than that. A function with more than that is retarded. This would be different for large entries like locally allocated arrays.

		size ::= Size;
		// Generate  (… ??? stroke)
		firstFreeWord_bloombit ::= FIRST1BIT WordsFreeBloom;
		// we cannot clear this actually, because we want to know 
		firstFreeWord_bloomidx ::= POPCNT (firstFreeWord_bloombit-1); // can be removed if ^.

		// NOTE: Can also use FIRST1POS + BTR here. FIRST1POS would be 3-4 Intel, 1-2 AMD cycles. -- not really, we had a bug before.
		firstFreeWord_slot_bits ::= WordsFree[firstFreeWord_bloomidx];
		firstFreeWord_slot_bit ::= FIRST1BIT firstFreeWord_slot_bits;
		// clear the entry in the slot.
		firstFreeWord_slot_bits ^= firstFreeWord_slot_bit;

		// clear bloom bit if we exhausted the slot.
		firstFreeWord_bloombit := firstFreeWord_slot_bits ?? 0 : firstFreeWord_bloombit;
		WordsFreeBloom ^= firstFreeWord_bloombit;
		
		WordsFree[firstFreeWord_bloomidx] := firstFreeWord_slot_bits;
		firstFreeWord_idx ::= POPCNT (firstFreeWord_slot_bit - 1); // can be removed if FIRST1POS

		// We can probably do this better.
		index ::= (firstFreeWord_bloomidx << 6) | firstFreeWord_idx;
		index := firstFreeWord_bloombit ?? size : index;

		// Now, we do generic tracking.
		size += index == size;
		Size := size;
		PeakUsed := (PeakUsed < size) ?? size : PeakUsed;
		= index;
	}

	// Constant-time, branch-less freeing of stack space.
	free_8(index: U4) VOID --
	{
		size ::= Size;
		size := (index+1 == size) ?? index : size;
		Size := size;

		// NOTE: does not properly reset size if there is a hole. We could properly reset size if we looked up the bloom. But 

		clearBit ::= <U8>(index < 64*64); // if 0, the rest turns into nop.
		// rotation saves us an &63, since it is already guaranteed index%64, which shifting isn't.
		WordsFree[(index >> 6) & 63] |= (clearBit <<< index);
		WordsFreeBloom |= clearBit << (index >> 6);
	}

	recalculate_size() VOID --
	{
		IF(Size)
			DO(i ::= (Size-1) >> 6)
			{
				w ::= WordsFree[i];
				IF(~w)
				{
					Size := (i<<6) + LAST0POS w;
					RETURN;
				}
			} WHILE(i--)

		Size := 0;
	}
}

// Actually, this belongs in the stage-1 code generator. Stage-2 only consumes instructions to print.
::rlc::codegen::x86 BumpStackFrame {
	Used: U4;
	PeakUsed: U4;
	ScopeDepth: U2;
	Scopes: U4[1024];
}