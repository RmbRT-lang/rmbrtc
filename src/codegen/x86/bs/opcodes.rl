(/ ABOUT THIS MACHINE CODE GENERATOR:

	bs: braindead simple / bullshit code generator

	It is intended to be a throwaway, or reference implementation. The focus is on ease of implementation, and correctness, and to gain experience. It should not make it into the final version of the compiler, except maybe as a niche flag for sanity checking.

	The need:
		- I do not fully understand what the final code generator should be like, so I need a reference point.
		- We want to cut down the compile times massively to make development fun again, which means we need to finally get away from the bootstrap compiler.
		- We need to identify specific optimisation cases and what contextual knowledge they demand from the IR (such as: thiscall with the same this-pointer as the current function). Thinking hard about code generation will allow us to see exactly what IR we want to consume.

	After it is implemented and running, we want to immediately replace it with a more sophisticated -O0 generator that generates better code as the new baseline.

	How it works:
		- It uses rax,rbx,rcx as inputs to instructions. Even immediates get loaded into these. All instructions work off of these registers, except for things like fixed jumps. This allows us to only have one form per instruction, even if the code gets larger.
		- abcd are reserved for clobbering by instructions.
		- All locals are always stored on stack.
		- Registers used:
			- A0 = RAX / RDX:RAX (extended)
			- A1 = RCX
			- A2 = RBX
			- R0 = RAX / RDX:RAX (extended)
			- R1 = RDX (separate)
			This means we do NOT move R1 to A1 automatically, but R0 is automatically A0.
		- RDI, RSI are used as function parameters, and RAX is the return value.
			- Further parameters can be put into RCX,RBX,RDX, and on the stack (pushed left to right?)
			=> This way, we can call most functions cheaply, without going through memory. Maybe this also makes returns cheaper? And since A0-A2 are per-instruction  temporary values, we also do not need to spill them. And if a function does not need a stack frame, that would be even cheaper.
			=> RDI: return value pointer. This allows us to return structured values straight into the memory address we want them at.
			=> RSI: argument pointer??? Such as thisptr. ???

	Plan for after this is finished:
		- use r8-15 as cache to reduce spills and loads.
		- add forms that can work on arbitrary registers.
		- add instruction forms that use immediates.
		- no longer keep abcd reserved, and allow them to situationally also hold locals.
		- figure out a neat way to make use of jrcxz. Ideally, we use this for pointers or something. But sadly, we would then have to 

	Functionality:
		- [X] arithmetic
		- [X] logic (setcc)
		- [X] branches (jcc)
		- [ ] ifs
		- [ ] loops
		- [ ] switches
		- [ ] variable allocation
		- [X] push/pop-based temporaries
		- [X] enter/leave/ret
		- [X] rbp-based local loading
		- [X] rbp-based local writing
		- [ ] calls
		- [ ] C-compatible / EXTERN calls (platform-specific ABI)
		- [ ] proper parameters
		- [ ] pointer offsets
		- [ ] this-pointer (rdi?)
	Later (-O0 version):
		- [ ] in-place RMW operations (inc [rax]; etc.)
		- [ ] fused load-compute operations (add rax, [rcx]; etc.)
		- [ ] rbp-based temporaries / abolishion of push/pop
				(NOTE: x86 stack engine makes push/pop basically free, but we still get memory aliasing, which causes dependencies, so we should not use it to store temporaries, but rather for suspending context, such as around function calls).
		- [ ] r8-r15 register usage for locals and temporaries instead of stack
		- [ ] allow operations on registers besides rax / rcx
				(basically RMW operations for register-based temporaries to reduce amount of register shuffling in complex expressions).
		- [ ] tail calls

	Final -O0 goal:
		- at least as fast as GCC's -O0 generation, but ideally at least twice as fast, or even around as fast as -O1 (which is up to ~10x faster than GCC's -O0).
		- proper use of immediates in instructions instead of loading them into registers first
		- at least using r8-r15
		- capable of inlining and eliminating values (although that is mostly a task of the IR stage)

		The -O0 setting should give quite good code that is not expensive to generate. It should run faster than GCC's -O0, which is crappily slow, we want to get at least within 5x-2x of the limits, instead of 10x or less. This is the baseline for the 1M LOC/s goal.

	Final -O1 goal:
		- near-optimal register usage, and fused or shorter instructions (such as using 32-bit registers when possible, without always insisting on 64-bit operations and value extensions).
		- stronger optimisation of the IR.

		The -O1 setting should care less about compile speed, and more about optimal code. It does not need to reach the 1M LOC/s performance goal. It should get within 80% of the limits.

	Final -O2 goal:
		- Extensive IR optimisations and reasoning, allowed to be slow. For release builds.
		- Extensive machine code optimisations, with a lot of effort spent on register allocation and spill reduction.

		It should get as close to the limits as possible.

	NOTE regarding debuggability:
		We do not want to support debugging for the executable. Instead, we want to write a simulator which is its own code gen backend, which then interprets the IR or something, so it has full inspectability down to the type system. The simulator is the debugger, so it will also not work with gdb or anything. The simulator might even use a mix of direct interpretation, source code inspection, and JIT compilation for when we skip over entire functions, so that we can at least run at -O0 speeds in the debugger. It can then manually insert breakpoints, maybe? And before each breakpoint, it will serialise the whole local state, and afterwards refresh it, so that we can always switch between stepping (IR interpretation) and skipping (-O0 execution). That way, we only need one kind of debugger, which will work for all backends, and it will be higher quality, because it fully supports our language and understands the source code. Each backend will only need to be able to generate a version of a function with or without breakpoints (and a breakpoint just serialises all registers into a snapshot), and if necessary, do that via a full -O0 recompilation. So the bar is pretty low for adding full debugger support for a new backend. Which means we could even have it in the browser, which means we can have a full browser-based IDE. And of course it would also run natively since we would be using RGL, etc., and the basic runtime provides the same interface for graphics and input on all platforms.


	== Observations: ==
	
	We only seem to need very few code paths in the generator:
		- All computations can be put into a single switch case and table-driven, because they have fixed opcode sequences and follow a fixed input/output pipeline scheme (modular).
		- Any operation involving jumps or immediates needs a special switch case
		- local / temp loads and stores need their own case

	We could even do something like this:
		1. pass over all instructions, flagging those that have dynamic size and/or need dynamic opcodes (branchlessly / table-driven).
		2. pass over all flagged instructions (popcnt/first1bit sparse flag loop) and compute their size. We could even have multiple loops, one for each kind of operation, based on shared size computation logic, and then table-drive that. Remember where immediates need to go, or where each instruction starts?
		3. pass over all instructions, generating the static part of the opcode.
		4. pass over all flagged instructions, filling in only the immediates
		5. fix all jumps.

	This way, we would only have a few branch misses per function, and lots of very tight, branchless loops. It should be much faster than having a branch miss for operation, especially for larger functions (which we will have a lot of if we inline a lot).

	I think we could even batch this logic over multiple functions, because it would no longer really depend on anything per-function (except maybe padding, but that's easy to do).


	== Thoughts ==
		- JRCXZ only supports rel8 jumps, and is apparently slow (at least in loops).
			1. Do we even want jumps on pointers? Yes, for IF(pointer) something(pointer);
				=> However, that means we need to know how large the IF body is before we can decide which one to use.
			2. it requires that we suddenly use RCX for a value instead of RAX.
			3. We could try to use it for division, but then we would have branching division with potential double stalls (miss + division latency). And it does not feature a cmov equivalent.

			In general, we do not want to pay for stuff that the CPU would just let us crash and recover on, especially if it is unintended division by 0 or nullptr. For a 0-allowing division, we should prefer a branchless version, probably.

			So that only really leaves us with IF-guarded nullable pointers that we want to use in RCX for the purpose of JRCXZ. The same would also work for enums that have a 0-value as invalid, and are used in an IF. Or for any integers that have 0 as invalid. It would save us 3 bytes on each check (2 vs 5), making it almost free. But since we also do not have JNRCXZ, we can only really use the if0 case as the unlikely case.

			This means we need to do the extra work of tagging ahead of time whether a value will be used in an if != 0 check, and whether the if's body is <128 bytes. A value tagged like that will need different instructions, as it now works on RCX instead of RAX. And if we were to shift it by an dynamic amount, it would first need to go into RAX again anyway. So it would require quite the complex logic for not that much of a gain, especially in the BS code generator.

/)
::rlc::codegen::x86::bs Generator
{
	{}:
		Temporaries (NOINIT),
		UnpatchedJump (NOINIT),
		Scopes (NOINIT);

	ScopeEnd {
		RefCount: U1;
		Start: U4;
		Refs: U4[14];
	}

	CommandBuffer: RAW[]; // Must be "large enough".
	CommandProgress: U4;

	[Int]varbytes(opcode: Int!, size: U1) VOID -- {
		CommandBuffer[CommandProgress] := opcode;
		CommandProgress += size;
	}

	[#size; Int]bytes(opcode: Int!) VOID -- {
		CommandBuffer[CommandProgress] := opcode;
		CommandProgress += size;
	}

	// LOAD A0-A2 from immediate constant.
	// x86 register encoding order: ADCB
	// x86 spills: dx for mul, div. Also used as second output or long first input. cx for counters and as shift amount. ax as primary accumulate-type input & output.
	// So let's use A0 = A, A1 = C as first two inputs, with A = R0 and D = R1.

	// OK:
	/// MOV rax/eax, imm32/imm64; or XOR eax, eax; mov al, imm8
	load_a0_imm_u1(imm: U1) VOID -- { [#3]bytes(0r31C0B000); [#1]bytes(imm); }
	load_a0_imm_u2(imm: U2) VOID -- { load_a0_imm_u4(imm); }
	load_a0_imm_u4(imm: U4) VOID -- { [#1]bytes(0rB8); [#4]bytes(imm); }
	load_a0_imm_u8(imm: U8) VOID -- { [#2]bytes(0r48B8); [#8]bytes(imm); }

	/// rcx/ecx
	load_a1_imm_u1(imm: U1) VOID -- { [#3]bytes(0r31C9B100); [#1]bytes(imm); }
	load_a1_imm_u2(imm: U2) VOID -- { load_a1_imm_u4(imm); }
	load_a1_imm_u4(imm: U4) VOID -- { [#1]bytes(0rB9); [#4]bytes(imm); }
	load_a1_imm_u8(imm: U8) VOID -- { [#2]bytes(0r48B9); [#8]bytes(imm); }

	/// rbx/ebx
	load_a2_imm_u1(imm: U1) VOID -- { [#3]bytes(0r31DBB300); [#1]bytes(imm); }
	load_a2_imm_u2(imm: U2) VOID -- { load_a2_imm_u4(imm); }
	load_a2_imm_u4(imm: U4) VOID -- { [#1]bytes(0rBB); [#4]bytes(imm); }
	load_a2_imm_u8(imm: U8) VOID -- { [#2]bytes(0r48BB); [#8]bytes(imm); }

	// TODO: make an assembler that takes an enum/tagged union description of an instruction, and creates the opcode, like :mov(:eax, :eax), and then build the instruction tables at compile time or something. Hardcoding them by hand is a bit risky (typos) and hard to maintain (unreadable).

	// LOAD A0-A2 from local variable -- there is also a imm8 offset version...
	// We always load a zero/sign extended U8. We never operate on small values.
	// DIRTY:
	//localaddr(id: U2) VOID -- { [#4]bytes(Temporaries[id].Stack); }

	ENUM LoadType {
		a0_u1,
		a0_u2,
		a0_u4,
		a0_s1,
		a0_s2,
		a0_s4,
		a0_whole,
		a1_u1,
		a1_u2,
		a1_u4,
		a1_s1,
		a1_s2,
		a1_s4,
		a1_whole,
		a2_u1,
		a2_u2,
		a2_u4,
		a2_s1,
		a2_s2,
		a2_s4,
		a2_whole
	}

	load_local(t: LoadType, off: S4) VOID --
	{
		// LOCAL LOADS: lower U4 is rel8 opcode, upper U4 is rel32 opcode.
		/// MOVZX eax, byte/word [rbp-imm]
		/// MOV eax, dword [rbp-imm]
		/// MOV rax, [rbp-imm]
		STATIC k_load_local: {U8, U1}[TABLE LoadType]#(
			:a0_u1_r8   (0r0FB6450000000000,3), :a0_u1_r32   (0r0FB6850000000000,3),
			:a0_u2_r8   (0r0FB7450000000000,3), :a0_u2_r32   (0r0FB7850000000000,3),
			:a0_u4_r8   (0r8B45000000000000,2), :a0_u4_r32   (0r8B85000000000000,2),
			:a0_s1_r8   (0r480FBE4500000000,4), :a0_s1_r32   (0r480FBE8500000000,4),
			:a0_s2_r8   (0r480FBF4500000000,4), :a0_s2_r32   (0r480FBF8500000000,4),
			:a0_s4_r8   (0r4863450000000000,3), :a0_s4_r32   (0r4863850000000000,3),
			:a0_whole_r8(0r488B450000000000,3), :a0_whole_r32(0r488B850000000000,3),
			:a1_u1_r8   (0r0FB64D0000000000,3), :a1_u1_r32   (0r0FB68D0000000000,3),
			:a1_u2_r8   (0r0FB74D0000000000,3), :a1_u2_r32   (0r0FB78D0000000000,3),
			:a1_u4_r8   (0r8B4D000000000000,2), :a1_u4_r32   (0r8B8D000000000000,2),
			:a1_s1_r8   (0r480FBE4D00000000,4), :a1_s1_r32   (0r480FBE8D00000000,4),
			:a1_s2_r8   (0r480FBF4D00000000,4), :a1_s2_r32   (0r480FBF8D00000000,4),
			:a1_s4_r8   (0r48634D0000000000,3), :a1_s4_r32   (0r48638D0000000000,3),
			:a1_whole_r8(0r488B4D0000000000,3), :a1_whole_r32(0r488B8D0000000000,3),
			:a2_u1_r8   (0r0FB65D0000000000,3), :a2_u1_r32   (0r0FB69D0000000000,3),
			:a2_u2_r8   (0r0FB75D0000000000,3), :a2_u2_r32   (0r0FB79D0000000000,3),
			:a2_u4_r8   (0r8B5D000000000000,2), :a2_u4_r32   (0r8B9D000000000000,2),
			:a2_s1_r8   (0r480FBE5D00000000,4), :a2_s1_r32   (0r480FBE9D00000000,4),
			:a2_s2_r8   (0r480FBF5D00000000,4), :a2_s2_r32   (0r480FBF9D00000000,4),
			:a2_s4_r8   (0r48635D0000000000,3), :a2_s4_r32   (0r48639D0000000000,3),
			:a2_whole_r8(0r488B5D0000000000,3), :a2_whole_r32(0r488B9D0000000000,3)
			);

		lut: U8 := k_load_local[t];
		opcode: U4 := off == <S1>(off) ?? lut : lut >> 32;
		offsize ::= off == <S1>(off) ?? 1 : 4;
		opsize ::= (0334423333442333344233 >> 3*U1 t) & 7;
		varbytes(opcode, opsize);
		varbytes(off, offsize);
	}


	// STORE R0-R1 to local variable -- there is also an imm8 variant
	ENUM ResultStoreType {
		r0_1,
		r0_2,
		r0_4,
		r0_8,
		r1_1,
		r1_2,
		r1_4,
		r1_8
	}


	store_local(t: ResultStoreType, off: S4) VOID --
	{
		// lower U4: rel8 offset, upper U4: rel32 offset.
		// OK:
		STATIC k_store_local: {U8,U1}[TABLE ResultStoreType]#(
			:r0_1_r8(0r8845000000000000, 2), :r0_1_r32(0r8885000000000000, 2),
			:r0_2_r8(0r6689450000000000, 3), :r0_2_r32(0r6689850000000000, 3),
			:r0_4_r8(0r8945000000000000, 2), :r0_4_r32(0r8985000000000000, 2),
			:r0_8_r8(0r4889450000000000, 3), :r0_8_r32(0r4889850000000000, 3),
			:r1_1_r8(0r8855000000000000, 2), :r1_1_r32(0r8895000000000000, 2),
			:r1_2_r8(0r6689550000000000, 3), :r1_2_r32(0r6689950000000000, 3),
			:r1_4_r8(0r8955000000000000, 2), :r1_4_r32(0r8995000000000000, 2),
			:r1_8_r8(0r4889550000000000, 3), :r1_8_r32(0r4889950000000000, 3));

		lut: U8 := k_store_local[t];
		opcode ::= off == <S1>(off) ?? lut : lut >> 32;
		offsize ::= off == <S1>(off) ?? 1 : 4;
		opsize ::= 0r0203020302030203 >> 8*U1 t;
		[U4]varbytes(opcode, opsize);
		varbytes(off, offsize);
	}

	// For longer expressions, we can just push/pop for now. Later on, we want to use registers instead.
	// OK:
	push_a0() VOID -- { [#1]bytes(0r50); }
	push_a1() VOID -- { [#1]bytes(0r51); }
	push_r1() VOID -- { [#1]bytes(0r52); }
	pop_a0() VOID -- { [#1]bytes(0r58); }
	pop_a1() VOID -- { [#1]bytes(0r59); }


	ENUM Computation {
		add,
		sub,
		neg,
		inc,
		dec,
		mul_u,
		mul_s,
		divmod_u,
		divmod_s,
		shl,
		shr_u,
		shr_s,
		ror_1,
		ror_2,
		ror_4,
		ror_8,
		rol_1,
		rol_2,
		rol_4,
		rol_8,
		not,
		and,
		xor,
		or,
		zx_1,
		zx_2,
		zx_4,
		sx_1,
		sx_2,
		sx_4,
		popcnt,
		bswap_2,
		bswap_4,
		bswap_8,
		first1bit,
		first1pos_tzcnt,
		first1pos_bsf_1,
		first1pos_bsf_2
	}

	// take IR code and generate a sequence of machine instructions (enum) from it. Afterwards, this can then be used to generate bytecode.
	transform_ir_to_instructions(ir: IR) {U8, U1} {
		// we might need multiple instructions to achieve a single operation, such as first0bit, which exceeds 8 bytes to encode. So we might need a preprocessing pass over all instructions that basically "microcodes" the instruction stream by possibly expanding it into more separate instructions. Actually, we want to do this step already before that, when we generate the abstract instruction sequence from the IR.
		STATIC k_microcode: {U1};

		DIE;
	}

	// TODO: create one big enum / table, containing all bytecode snippets and their sizes. Then, create a second table that lets us print any bytecode sequence branchlessly, potentially appending an immediate. Then, write a printer that reads an 8-aligned word, takes a bytecode sequence, and then within the register, applies it, potentially spilling into a second register. Then, it writes both registers back, 8-aligned, and increments the progress. That way, we do not have constant unaligned writes that break the readback optimisation of the CPU; instead, we have naturally aligned read/modify/write cycles. We still end up with a huge dependency chain, though. Although we could probably construct the byte sequence we want to write first, then load the old, partially written word, and apply it via a mask. That way, we should be able to have some out-of-order execution. Or we keep the last partially written word in a register, that would allow us to just do one write per operation, maybe two, but no readbacks.
	ENUM ByteCodeSnippet {
		// Immediates: these are placeholders for putting in an immediate value, indicating its size.
		imm1, imm2, imm4, imm8,
		// Computation
		add, sub, neg, inc, dec,
		mul_u, mul_s, divmod_u, divmod_s,
		shl, shr_u, shr_s,
		ror_1, ror_2, ror_4, ror_8,
		rol_1, rol_2, rol_4, rol_8,
		not, and, xor, or,
		zx_1, zx_2, zx_4,
		sx_1, sx_2, sx_4,
		popcnt,
		bswap_2, bswap_4, bswap_8,
		first1bit,

		first1pos_tzcnt,
		first1posz_bsf_nop_1,
		first1posz_bsf_nop_2,
		first1posz_bsf_clobber_1,
		first1posz_bsf_clobber_2,
		first1posnz_bsf,

		ilog2_lzcnt_1,
		ilog2z_lzcnt_2,
		ilog2nz_lzcnt_2_nz,
		ilog2z_bsr_nop_1,
		ilog2z_bsr_nop_2,
		ilog2z_bsr_clobber_1,
		ilog2z_bsr_clobber_1,
		ilog2nz_bsr,

		// Local loads
		lload_a0_u1_r8, lload_a0_u1_r32,
		lload_a0_u2_r8, lload_a0_u2_r32,
		lload_a0_u4_r8, lload_a0_u4_r32,
		lload_a0_s1_r8, lload_a0_s1_r32,
		lload_a0_s2_r8, lload_a0_s2_r32,
		lload_a0_s4_r8, lload_a0_s4_r32,
		lload_a0_whole_r8, lload_a0_whole_r32,

		lload_a1_u1_r8, lload_a1_u1_r32,
		lload_a1_u2_r8, lload_a1_u2_r32,
		lload_a1_u4_r8, lload_a1_u4_r32,
		lload_a1_s1_r8, lload_a1_s1_r32,
		lload_a1_s2_r8, lload_a1_s2_r32,
		lload_a1_s4_r8, lload_a1_s4_r32,
		lload_a1_whole_r8, lload_a1_whole_r32,

		lload_a2_u1_r8, lload_a2_u1_r32,
		lload_a2_u2_r8, lload_a2_u2_r32,
		lload_a2_u4_r8, lload_a2_u4_r32,
		lload_a2_s1_r8, lload_a2_s1_r32,
		lload_a2_s2_r8, lload_a2_s2_r32,
		lload_a2_s4_r8, lload_a2_s4_r32,
		lload_a2_whole_r8, lload_a2_whole_r32,

		// Local stores
		lstore_r0_1_r8, lstore_r0_1_r32,
		lstore_r0_2_r8, lstore_r0_2_r32,
		lstore_r0_4_r8, lstore_r0_4_r32,
		lstore_r0_8_r8, lstore_r0_8_r32,
		lstore_r1_1_r8, lstore_r1_1_r32,
		lstore_r1_2_r8, lstore_r1_2_r32,
		lstore_r1_4_r8, lstore_r1_4_r32,
		lstore_r1_8_r8, lstore_r1_8_r32,

		// Conditions
		bool_lt_u, bool_lt_s, bool_le_u, bool_le_s,
		bool_gt_u, bool_gt_s, bool_ge_u, bool_ge_s,
		bool_eq, bool_ne,
		bool_true, bool_false,
		bool_neg, bool_nneg,

		// Conditional jumps
		jc_lt_u, jc_lt_s, jc_le_u, jc_le_s,
		jc_gt_u, jc_gt_s, jc_ge_u, jc_ge_s,
		jc_eq, jc_ne,
		jc_true, jc_false,
		jc_neg, jc_nneg,

		// Arguments
		pass_arg_r0, pass_arg_r1 := pass_arg_imm8_2,

		pass_arg_imm_s1, pass_arg_imm_s2, pass_arg_imm_s4,
		pass_arg_imm_8_1, // mov rdx, imm64; push rdx -- do we want to change this so as to not clobber rdx (ret1)?

		// Miscellaneous
		random_1,
		random_2,
		random_4,
		random_8,
		rdtsc,
		rdtscp,
		edx_eax_to_rax, // follow-up to rdtsc/rdtscp
		prefetch_read,
		prefetch_write,
		prefetch_nta,
		lfence,
		mfence,

		// temporary registers
		r0_to_t0,
		r0_to_t1,
		r0_to_t2,
		r0_to_t3,
		r0_to_t4,
		r0_to_t5,
		r0_to_t6,
		r0_to_t7,

		r1_to_t0,
		r1_to_t1,
		r1_to_t2,
		r1_to_t3,
		r1_to_t4,
		r1_to_t5,
		r1_to_t6,
		r1_to_t7,

		t0_to_a0,
		t1_to_a0,
		t2_to_a0,
		t3_to_a0,
		t4_to_a0,
		t5_to_a0,
		t6_to_a0,
		t7_to_a0,

		t0_to_a1,
		t1_to_a1,
		t2_to_a1,
		t3_to_a1,
		t4_to_a1,
		t5_to_a1,
		t6_to_a1,
		t7_to_a1
	}

	temp_load(a: U1, t: U1) ByteCodeSnippet -- := <U1>(ByteCodeSnippet::t0_to_a0) + 8*a + t;
	temp_store(r: U1, t: U1) ByteCodeSnippet -- := <U1>(ByteCodeSnippet::r0_to_t0) + 8*r + t;

	print_bytecodes(write: U8[], code: ByteCodeSnippet[#], immediates: U8 []) U4 {
		STATIC k_bytecode_snippets: {U8,U1}[TABLE ByteCodeSnippet] (
			:imm1     (0, 1),
			:imm2     (0, 2),
			:imm4     (0, 4),
			:imm8     (0, 8),
			:add      (0r4801C80000000000,3),
			:sub      (0r4829C80000000000,3),
			:neg      (0r48F7D00000000000,3),
			:inc      (0r48FFC00000000000,3),
			:dec      (0r48FF800000000000,3),
			:mul_u    (0r48F7E10000000000,3),
			:mul_s    (0r48F7E90000000000,3),
			:divmod_u (0r31D248F7F1000000,5), /// xor edx, edx; div rcx;
			:divmod_s (0r31D248F7F9000000,5),
			:shl      (0r48D3E00000000000,3),
			:shr_u    (0r48D3E80000000000,3),
			:shr_s    (0r48D3F80000000000,3),
			:ror_1    (0rD2C8000000000000,2),
			:ror_2    (0r66D3C80000000000,3),
			:ror_4    (0rD3C8000000000000,2),
			:ror_8    (0r48D3C80000000000,3),
			:rol_1    (0rD2C0000000000000,2),
			:rol_2    (0r66D3C00000000000,3),
			:rol_4    (0rD3C0000000000000,2),
			:rol_8    (0r48D3C00000000000,3),
			:not      (0r48F7D00000000000,3),
			:and      (0r4821C80000000000,3),
			:xor      (0r4831C80000000000,3),
			:or       (0r4809C80000000000,3),
			:zx_1     (0r0FB6C00000000000,3),
			:zx_2     (0r0FB7C00000000000,3),
			:zx_4     (0r89C0000000000000,2),
			:sx_1     (0r480FBEC000000000,4),
			:sx_2     (0r480FBFC000000000,4),
			:sx_4     (0r4863C00000000000,3),
			:popcnt   (0rF3480fB8C0000000,5),
			:bswap_2  (0r86E0000000000000,2),
			:bswap_4  (0r0FC8000000000000,2),
			:bswap_8  (0r480FC80000000000,3),
			:first1bit(0r31D24829C24821D0,8),
			// This is always preferred when it is supported. Otherwise, we use a fallback using bsf.
			:first1pos_tzcnt(0rF3480FBCC0000000,5),
			// note: we could have used mov rax, 64; bsf rax, a0;, as bsf leaves rax unmodified in the 0 case, which would have been compact, but since we currently use bsf rax, rax;, we cannot pre-set rax with a value. In a later version of the compiler, or if we could have a version where we use either rax or edx as first input, that could be used to remove one instruction from the sequence.
			// What should FIRST1POS 0 return? -1? 64? FIRST0POS -1 should be 64 or -1? Should it at all be defined?
			// FIRST/LAST*BIT should be 0 if there is none.
			// BITPOS counterparts should be identical for flipped values.
			/// xor edx, edx; mov dl, 64;
			:first1posz_bsf_1(0r31D2B240, 4),
			/// bsf rdx, rax; mov eax, edx
			:first1posz_bsf_nop_2(0r480FBCD089D00000, 6), // if bsf rdx, 0 is a nop.
			/// bsf rax, rax; cmovz eax, edx;
			:first1posz_bsf_clobber_2(0r480FBCC00F44C200,7), // if bsf rax, 0 clobbers rax
			:first1posnz_bsf(0r480FBCC000000000, 4),
			// LAST1POS, when given 0, what should it return? -1? Yeah. Because we assume 0-extended, that's why LAST0POS would return 64. It should just be an alias to ILOG2.

			// LAST0POS should be an alias to ILOG2 ~x.
			// ILOG2 is particularly annoying to implement. ILOG2Z returns -1 for 0, NZ can't handle 0.
			:ilog2_lzcnt_1       (0rF3480FBDD031C0B0, 8),
			:ilog2z_lzcnt_2      (0r3F4829D000000000, 4),
			:ilog2nz_lzcnt_2_nz  (0r3F29D00000000000, 3),
			:ilog2z_bsr_nop_1    (0r31D2F7D2480FBDD0, 8),
			:ilog2z_bsr_nop_2    (0r4889D00000000000, 3),
			:ilog2z_bsr_clobber_1(0r31D2F7D2480FBDC0, 8),
			:ilog2z_bsr_clobber_1(0r480F44C200000000, 4),
			:ilog2nz_bsr         (0r480FBDC000000000, 8),

			// local loads
			:lload_a0_u1_r8    (0r0FB6450000000000,3),
			:lload_a0_u1_r32   (0r0FB6850000000000,3),
			:lload_a0_u2_r8    (0r0FB7450000000000,3),
			:lload_a0_u2_r32   (0r0FB7850000000000,3),
			:lload_a0_u4_r8    (0r8B45000000000000,2),
			:lload_a0_u4_r32   (0r8B85000000000000,2),
			:lload_a0_s1_r8    (0r480FBE4500000000,4),
			:lload_a0_s1_r32   (0r480FBE8500000000,4),
			:lload_a0_s2_r8    (0r480FBF4500000000,4),
			:lload_a0_s2_r32   (0r480FBF8500000000,4),
			:lload_a0_s4_r8    (0r4863450000000000,3),
			:lload_a0_s4_r32   (0r4863850000000000,3),
			:lload_a0_whole_r8 (0r488B450000000000,3),
			:lload_a0_whole_r32(0r488B850000000000,3),

			:lload_a1_u1_r8    (0r0FB64D0000000000,3),
			:lload_a1_u1_r32   (0r0FB68D0000000000,3),
			:lload_a1_u2_r8    (0r0FB74D0000000000,3),
			:lload_a1_u2_r32   (0r0FB78D0000000000,3),
			:lload_a1_u4_r8    (0r8B4D000000000000,2),
			:lload_a1_u4_r32   (0r8B8D000000000000,2),
			:lload_a1_s1_r8    (0r480FBE4D00000000,4),
			:lload_a1_s1_r32   (0r480FBE8D00000000,4),
			:lload_a1_s2_r8    (0r480FBF4D00000000,4),
			:lload_a1_s2_r32   (0r480FBF8D00000000,4),
			:lload_a1_s4_r8    (0r48634D0000000000,3),
			:lload_a1_s4_r32   (0r48638D0000000000,3),
			:lload_a1_whole_r8 (0r488B4D0000000000,3),
			:lload_a1_whole_r32(0r488B8D0000000000,3),

			:lload_a2_u1_r8    (0r0FB65D0000000000,3),
			:lload_a2_u1_r32   (0r0FB69D0000000000,3),
			:lload_a2_u2_r8    (0r0FB75D0000000000,3),
			:lload_a2_u2_r32   (0r0FB79D0000000000,3),
			:lload_a2_u4_r8    (0r8B5D000000000000,2),
			:lload_a2_u4_r32   (0r8B9D000000000000,2),
			:lload_a2_s1_r8    (0r480FBE5D00000000,4),
			:lload_a2_s1_r32   (0r480FBE9D00000000,4),
			:lload_a2_s2_r8    (0r480FBF5D00000000,4),
			:lload_a2_s2_r32   (0r480FBF9D00000000,4),
			:lload_a2_s4_r8    (0r48635D0000000000,3),
			:lload_a2_s4_r32   (0r48639D0000000000,3),
			:lload_a2_whole_r8 (0r488B5D0000000000,3),
			:lload_a2_whole_r32(0r488B9D0000000000,3),

			// Local stores
			:lstore_r0_1_r8(0r8845000000000000, 2), :lstore_r0_1_r32(0r8885000000000000, 2),
			:lstore_r0_2_r8(0r6689450000000000, 3), :lstore_r0_2_r32(0r6689850000000000, 3),
			:lstore_r0_4_r8(0r8945000000000000, 2), :lstore_r0_4_r32(0r8985000000000000, 2),
			:lstore_r0_8_r8(0r4889450000000000, 3), :lstore_r0_8_r32(0r4889850000000000, 3),
			:lstore_r1_1_r8(0r8855000000000000, 2), :lstore_r1_1_r32(0r8895000000000000, 2),
			:lstore_r1_2_r8(0r6689550000000000, 3), :lstore_r1_2_r32(0r6689950000000000, 3),
			:lstore_r1_4_r8(0r8955000000000000, 2), :lstore_r1_4_r32(0r8995000000000000, 2),
			:lstore_r1_8_r8(0r4889550000000000, 3), :lstore_r1_8_r32(0r4889950000000000, 3),

			// Logic
			/// cmp; setcc al
			:bool_lt_u (0r4839C80F92C00000, 6),
			:bool_lt_s (0r4839C80F9CC00000, 6),
			:bool_le_u (0r4839C80F96C00000, 6),
			:bool_le_s (0r4839C80F9EC00000, 6),
			:bool_gt_u (0r4839C80F97C00000, 6),
			:bool_gt_s (0r4839C80F9FC00000, 6),
			:bool_ge_u (0r4839C80F93C00000, 6),
			:bool_ge_s (0r4839C80F9DC00000, 6),
			:bool_eq   (0r4839C80F94C00000, 6),
			:bool_ne   (0r4839C80F95C00000, 6),
			/// test rax, rax; setcc al
			:bool_true (0r4885C00F95C00000, 6),
			:bool_false(0r4885C00F94C00000, 6),
			:bool_neg  (0r4885C00F98C00000, 6),
			:bool_nneg (0r4885C00F99C00000, 6),

			// branches
			/// cmp; jcc
			:jcc_lt_u (0r4839C80F82000000, 5),
			:jcc_lt_s (0r4839C80F8C000000, 5),
			:jcc_le_u (0r4839C80F86000000, 5),
			:jcc_le_s (0r4839C80F8E000000, 5),
			:jcc_gt_u (0r4839C80F87000000, 5),
			:jcc_gt_s (0r4839C80F8F000000, 5),
			:jcc_ge_u (0r4839C80F83000000, 5),
			:jcc_ge_s (0r4839C80F8D000000, 5),
			:jcc_eq   (0r4839C80F84000000, 5),
			:jcc_ne   (0r4839C80F85000000, 5),
			/// test rax, rax; jcc
			:jcc_true (0r4885C00F84000000, 5),
			:jcc_false(0r4885C00F85000000, 5),
			:jcc_neg  (0r4885C00F88000000, 5),
			:jcc_nneg (0r4885C00F89000000, 5),

			// arguments
			:pass_arg_r0(0r5000000000000000, 1),
			:pass_arg_r1(0r5200000000000000, 1),

			:pass_arg_imm_s1(0r6A, 1),
			:pass_arg_imm_s2(0r68, 1),
			:pass_arg_imm_s4(0r68, 1),
			:pass_arg_imm_8_1(0r48BA, 2),

			// Miscellaneous
			:random_1      (0r31C0660FC7F030E4, 7),
			:random_2      (0r31C0660FC7F00000, 6),
			:random_4      (0r0FC7F00000000000, 3),
			:random_8      (0r480FC7F000000000, 4),
			:rdtsc         (0r0F31000000000000, 2),
			:rdtscp        (0r0F01F90000000000, 3),
			:edx_eax_to_rax(0r48C1E2204809D000, 7),
			:prefetch_read (0r0F18080000000000, 3),
			:prefetch_write(0r0F0D080000000000, 3),
			:prefetch_nta  (0r0F18000000000000, 3), // has an actual 0-byte at the end.
			:lfence        (0r0FAEE80000000000, 3),
			:mfence        (0r0FAEF00000000000, 3),

			// temporary registers
			:r0_to_t0(0r4989C000, 3),
			:r0_to_t1(0r4989C100, 3),
			:r0_to_t2(0r4989C200, 3),
			:r0_to_t3(0r4989C300, 3),
			:r0_to_t4(0r4989C400, 3),
			:r0_to_t5(0r4989C500, 3),
			:r0_to_t6(0r4989C600, 3),
			:r0_to_t7(0r4989C700, 3),

			:r1_to_t0(0r4989D000, 3),
			:r1_to_t1(0r4989D100, 3),
			:r1_to_t2(0r4989D200, 3),
			:r1_to_t3(0r4989D300, 3),
			:r1_to_t4(0r4989D400, 3),
			:r1_to_t5(0r4989D500, 3),
			:r1_to_t6(0r4989D600, 3),
			:r1_to_t7(0r4989D700, 3),

			:t0_to_a0(0r4C89C000, 3),
			:t1_to_a0(0r4C89C800, 3),
			:t2_to_a0(0r4C89D000, 3),
			:t3_to_a0(0r4C89D800, 3),
			:t4_to_a0(0r4C89E000, 3),
			:t5_to_a0(0r4C89E800, 3),
			:t6_to_a0(0r4C89F000, 3),
			:t7_to_a0(0r4C89F800, 3),

			:t0_to_a1(0r4C89C100, 3),
			:t1_to_a1(0r4C89C900, 3),
			:t2_to_a1(0r4C89D100, 3),
			:t3_to_a1(0r4C89D900, 3),
			:t4_to_a1(0r4C89E100, 3),
			:t5_to_a1(0r4C89E900, 3),
			:t6_to_a1(0r4C89F100, 3),
			:t7_to_a1(0r4C89F900, 3)
		);

		first_word: U8;
		bit_progress: U4;
		FOR[hot](code) // We want to use a very similar loop to convert the IR to bytecode snippets.
		{
			bytecode ::= k_bytecode_snippets[IT].(0);
			imm ::= *immediates;
			bytecode := bytecode ?? bytecode : imm;
			// bytecode !?= imm;
			// bytecode := bytecode ELSE imm;
			immediates += !bytecode;
			size ::= k_bytecode_snippets[IT].(1);

			// TODO: rotation / shift / paste logic.
			// OR: we could have the printing of immediates as a separate special code. Then, the loop body becomes simpler, maybe? We still need a second word for the overflow, and we still need to swap out the first word if we cross a boundary, but we only end up with one write per iteration. ... Seems like there is not actually a real difference between both, except for the literal writing of the words to memory.
			bit ::= bit_progress & 63;
			first_word |= bytecode << (64-bit);
			second_word: U8 := bit ?? bytecode >> bit : 0;
			word ::= progress >> 3;
			write[word] := first_word;
			progress += size;
			new_word ::= progress >> 3;
			first_word := (new_word == word) ?? first_word : second_word;
		}
		= progress;
	}



	// - BOOL comparisons (yielding a concrete value).
	// - xor rax, rax; cmp/test r8, r9; setcc al; mov r8, rax;
	// IR: needs to differentiate between flags/branching comparison and comparisons as values. Maybe classify as multiple potential things, and then revisit and clarify later on. It can then be put into a lookup or something (inside the codegen) to turn it into a concrete single-value switch.
	// IR: Also needs to differentiate between uses of bools, like adding (adc), multiplying (movcc), etc., as this affects how they get generated.

	// CONTROL FLOW
	link_scope_end() VOID -- {
		(/scope: ?& := ScopeEnds.last();
		FOR(scope.Refs[FOR scope.RefCount])
			CommandBuffer[IT] += CommandProgress;
		scope.RefCount := 0;/)
	}

	else() VOID --
	{
		// Generate jump past the else.
		[#1]bytes(0rE9); // JMP near (S4 offset)
		ref ::= hole_rel_ip32();

		link_scope_end(); // all jumps that wanted to get to the else, will go here.
		//ScopeEnds.last() := ref; // reuse scope, register the jump from just now.
	}


	end_if() VOID --
	{
		link_scope_end();
		//ScopeEnds.drop_back();
	}

	rel_ip32(addr: U4) VOID -- { [#4]bytes(addr - (CommandProgress+4)); }
	hole_rel_ip32() U4 -- { ref ::= CommandProgress; rel_ip32(0); = ref; }

	end_loop() VOID --
	{
		[#1]bytes(0rE9); // JMP NEAR
		(/loop: ?& := ScopeEnds.last();
		rel_ip32(loop.Start); // JMP NEAR .start
		FOR(loop.Refs[FOR loop.RefCount])
			CommandBuffer[IT] += CommandProgress; // patch LOOP jmp.

		ScopeEnds.drop_back();/)
	}


	return(MaxStack: U4) VOID -- {
		// leave; ret
		IF(MaxStack) [#2]bytes(0rC9C3);
		// ret
		ELSE [#1]bytes(0xC3);
	}

	// at the end of the function, we insert this. We need empty stackframe support for recursion.
	// OK:
	enter(MaxStack: U4) VOID -- {
		// NOTE DIRTY: if we have no stackframe, then accessing stack-resident parameters would be troublesome, maybe. And then we also need a special no-leave RET.
		// Though, we could simply also just put the parameters into the stackframe. Then the caller would create the stackframe of the callee?
		// How would it work if we put leaf functions inside an already existing stackframe? We could then use RSP+offset, but calls would modify the RSP. So we might then instead want to use RBP as pointing to the tip of the callstack, or we use a separate register for that, such as rsi. That way, we can do calls and returns without full inlining, but still get to use local storage with a fixed rsp:
		// [D] [return] [rbp] [ [A] [ [B] [C] [tip] [return] ] [return] ]
		// This way, function [A] allocates space for [B], which already contains [C]. The [tip] register is then constant for the entire time of [A], and is a stable reference for locals. The return addresses of the calls come after the tip. This lets us make the calls cheaper and saves us the whole entry code for all leaf functions, at least up to 128 bytes of stack. Or we could place [tip] right in the middle, so that we can use the full 256 byte offset range. This way, almost all functions have no stackframe of their own, and they instead use simple call; ret; sequences. We can still use push/pop to suspend state. Probably 90% of functions would then not have a stackframe, or more, meaning we save 9 bytes per function. This should also make calls inside loops much cheaper, even without the need to inline them. And then we could use better stack packing to remove padding from the stackframes, allowing more functions to fit inside the combi frame. All other functions simply use the normal procedure, except for the functions that house the combi frame, as they also set up the [tip].
		// The problem with this approach is that we need to know the stackframe size of all called functions before calling them. Additionally, non-tail recursion breaks it, and having a function that does mixed calls to leaf functions and to non-leaf functions causes problems as well, as the inner functions would also create a combi frame. Still, it would be quite interesting for O1 or O2 to have that.
		IF!(MaxStack) RETURN;

		IF(MaxStack <= 0x7f)
		{
			// push rbp; mov rbp, rsp; sub rsp, MaxStack
			[#8]bytes(0r554889E54883EC00 | (U8 MaxStack<<56));
		} ELSE
		{
			[#7]bytes(0r554889E54881EC00);
			[#4]bytes(MaxStack);
		}
	}

	// OK:
	/// push rax / rdx
	pass_arg_r0() VOID -- { [#1]bytes(0r50); }
	pass_arg_r1() VOID -- { [#1]bytes(0r52); }

	// OK:
	/// push imm
	pass_arg_imm_s1(imm: S1) VOID -- { [#2]bytes(0r6A); [#1]bytes(imm); }
	pass_arg_imm_s2(imm: S2) VOID -- { pass_arg_imm_s4(imm); }
	pass_arg_imm_s4(imm: S4) VOID -- { [#1]bytes(0r68); [#4]bytes(imm); }
	pass_arg_imm_8(imm: S8) VOID -- { [#2]bytes(0r48BA); [#8]bytes(imm); [#1]bytes(0x52); } // mov rdx, ...; push rdx
}