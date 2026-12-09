INCLUDE "../../../../compiler/2/types.rl"
::rlc::codegen::x86::o0::register {
	(// Notes:
	- We only operate on 64-bit values, but we want to use shorter instructions where possible.
	- x64 registers are safe against clobbering, but for some operations, we prefer or need to use x32gp, especially a (mul/div), c (shift), d (a:d long outputs).
	- operations on x32 registers are shorter to encode.
	- x64 does not have h/l bytes, only l.
	- x32_special also only has l byte.
	- We can only use rax for unsigned multiplication, but we can multiply all other registers freely in signed mode.
	- 32-bit values on stack are more compact, get smaller instructions, and automatically 0-extend to 64-bit when writing to a register. However, to leverage 32-bit values on the stack, we need to enhance the stackframe manager to not just deal in words. /)

	ENUM RegisterType {
		x32_gp,
		x32_special,
		x64
	}

	// We could write a register allocator for everything except a,c,d, because those have special clobbering. And then manually allocate these registers. But then we kind of lose the benefit of a single, branchless register allocator.

	// How a variable is used or modified. This is not the fully analysed version.
	// The intent of this is to facilitate flow analysis, operation-dependent register allocation, operation elimination, etc.
	// Is this only for local variables, or also for all other kinds of values, such as pointers and pointed-to-memory, and globals?
	// This is very similar to the IR, but also contains special cases for x86-specific constraints, such as umul/smul, etc. We can thus do general optimisation on the IR, convert it to x86-specific descriptions, and then do specific optimisation on the x86-specific description.
	ENUM VariableAccess {
		// causality: loops, conditionals, returns, etc.
		barrier_loop,
		barrier_loop_condition,
		barrier_if_condition, // maybe merge both condition types?
		barrier_if,
		barrier_else,
		barrier_end, // end of if/else or loop.
		barrier_break_continue,
		barrier_return, // a return statement
		barrier_return_this, // do we need this?
		barrier_release,
		barrier_acquire,

		// These should be in the IR, not in the backend.
		// reference tracking: can we cache the value of the variable?
		value_mutable_unique,
		value_const_unique,
		value_shared_mutable,
		value_shared_const,
		value_threadshared_mutable,
		value_threadshared_const,

		// pointer tracking: can we cache the pointed-to value?
		pointer_mutable_unique,
		pointer_const_unique,
		pointer_shared_mutable,
		pointer_shared_const,
		pointer_threadshared_mutable,
		pointer_threadshared_const,

		// pointer aliasing constraints: what domain does a pointer point at?
		pointer_local,
		pointer_this,
		pointer_this_owned,
		pointer_arguments,
		pointer_globals,

		destroy, // end of lifetime.

		// all uses of a stored value.
		read,
		read_umul,
		read_smul,
		read_shift_amount,
		read_nonnull_check, // only caring about the predicate, not the value.
		read_nonnull_check_reuse_value, // for pointers for example: x?->y

		// all modifications to a value, including rmw.
		write, // assignment.
		rmw, // add, sub, and, or, xor, etc.: any left hand side accumulation.
		rmw_umul, // unsigned multiply lhs
		rmw_smul // signed multiply lhs
	}

	UNION ValueAccessTag {
		Sharing: { Constness, Sharedness };
		Write: InstructionID;
		RMW: InstructionID;
	}

	// When inlining a function, we want to interleave it with the surrounding code. We can take the causality graph of all variables and actions, and interleave small sequences (not entire code blocks).

	ENUM Operation {
		// causality: loops, conditionals, returns, etc.
		barrier_loop,
		barrier_if,
		barrier_else,
		barrier_end,
		barrier_break_continue,
		barrier_return,

		soft_call,
		barrier_impure_call,
		barrier_outlined_call,

		load,
		store,
		rmw,
		compute,
		nop
	}

	// We cannot use sp,bp for arbitrary stuff. Maybe one of both if we only use one of them for tracking the stack. Other than that, rdx is often clobbered, and rax is often needed, or preferred, as a fixed input slot. So we essentially get 8(x64) + 2-3(special) + 2 (gp) = 13 permanent registers, plus rax and occasionally rdx for temporaries, so 1-2 temporaries. That's 13 + 1-2 registers we can use.
	ENUM AllRegister { // Not sure we need this for anything... Maybe for register inspection during debugging or something?
		a,
		b,
		c,
		d,
		r8,
		r9,
		r10,
		r11,
		r12,
		r13,
		r14,
		r15,
		bp,
		di,
		si,
		sp // SP cannot be used for general purpose computation, because signals need it.
	}

	// SP is excluded, as it is required by the OS to point to a valid stack address. Also note that Windows does not have a 128-byte "red zone" below the stack pointer, so the caller of a leaf function has to pre-adjust the stack frame to make it fit on windows. That way, the leaf function can still skip the stack adjustment and simply assume that the stack pointer is already properly set up. We can have different logic for this on linux and windows maybe, but assuming no red zone exists is safer and should not cause problems. For non-leaf functions, we also assume we have no red zone.
	ENUM Register {
		a,
		b,
		c,
		d,
		r8,
		r9,
		r10,
		r11,
		r12,
		r13,
		r14,
		r15,
		bp, // OS only expects SP to be stack-related.
		di,
		si
	}

	// To allocate values to registers, we need to first analyse how they are used. Unsigned values that get multiplied definitely need RAX, and other values CAN be used in RAX, but only if other values do not need unsigned multiplication during their lifetime. So, first, we want to look at any values that definitely need to be in a specific register at a given moment. And then we want to assign other values ………

	// We could store constraints for 4³ = 64 combinations of 3 arguments in 1 64-bit word.
	// That way, we can easily see all valid combinations at once, and also maybe have an ordering.
	ENUM OperandConstraint {
		a, // accumulate-type instructions.
		cl, // shift amounts
		d_a, // division, requires spilling D and setting to 0 if it is not yet 0.
		immediate,
		memory
	}

	// Do we want to distinguish between D:A long form (mul) and D,A separate results (div/mod)? And how do we treat multiplications, as they affect two registers? The register allocator only handles single register evictions. Also, LEA does not destroy the inputs, while others always do.
	ENUM OutputConstraint {
		a,
		d_a, // multiplication (D:A), division (D,A)
		arg0,
		any,
		memory
	}
	// We also need to distinguish between RMW operations and those that only work on registers. Sometimes, RMW is preferrable over registers so that we do not spill any. But in other cases, we want to keep it in a register for subsequent reading, or chained operations. Which means, usage and types of operations dictate whether we even want to load something into a register to begin with.

	(/ Problems:
		- operations have different possible shapes and constraints.
		- we need to look at entire usage patterns of a value before we can decide anything about it.
		- multiple patterns compete over resources, so we cannot even decide just based on a single value's usage
		- the problem we are solving is not just register allocation or spilling patterns, it is also which operation variants to select and how to schedule them, and weighing the needs of multiple operations or values against each other. This means we need to look at the entire problem more holistically, become more familiar with doing it by hand, and then clearly grasp the principles and conceptualisations.
	/)

	k_register_types: RegisterType[TABLE Register] (
		:a(:x32_gp),
		:b(:x32_gp),
		:c(:x32_gp),
		:d(:x32_gp),
		:r8(:x64),
		:r9(:x64),
		:r10(:x64),
		:r11(:x64),
		:r12(:x64),
		:r13(:x64),
		:r14(:x64),
		:r15(:x64),
		:bp(:x32_special),
		:di(:x32_special),
		:si(:x32_special));
}