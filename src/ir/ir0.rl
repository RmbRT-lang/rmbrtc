::rlc::ir::ir0 {
	TYPE InstructionID := U2;
	TYPE VariableID := U2;
	TYPE Constness := U1;
	TYPE Sharedness := U1;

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

	UNION VariableAccessTag {
		Sharing: { Constness, Sharedness };
		Write: InstructionID;
		RMW: InstructionID;
	}

	// When inlining a function, we want to interleave it with the surrounding code. We can take the causality graph of all variables and actions, and interleave small sequences (not entire code blocks).

	// When we call a non-inlined function on a structured variable, we need to ensure it has the proper layout in memory and is up to date in memory. Or, we might want to make calls take the structure fields as registers. Maybe two versions or something?

	// For finally fast iterations, we want the simplest possible code generator.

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
		nop,
		eliminated
	}

	UNION Argument {
		Variable: {VariableID, VariableVersion};
	}

	UNION OperationTag {
		Variable: VariableID;
	}

	WorkingVariable {
		FirstAccess: U2;
		LastAccess: U2; // Variables::Access index.
		LastSharedness: U2;
	}

	Variables {
		Access {
			Type: @(8) VariableAccess;
			Tag: VariableAccessTag;
			Prev: U2;
			Next: U2;
		}

		Accesses: Access-std::Vec;
	}

	Operations {
		Ops: Operation-std::Vec;
		Reorder: U2-std::Vec;
	}

	WorkingFunction {
		Arguments: WorkingVariable-std::Vec;
		Locals: WorkingVariable-std::Vec;
		Code: Operations;
	}
}