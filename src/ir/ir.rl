// The abstract IR. Contains both the AST as well as
::rlc::ir
{
	ENUM Condition {
		zero,
		nonzero,
		flag,
		not_flag,
		any_flags,
		no_flags,
		e,
		ne,
		u_lt,
		u_le,
		u_ge,
		u_gt,
		s_lt,
		s_le,
		s_ge,
		s_gt
	}

	// Abstract machine code, containing only concrete operations.
	UNION MachineOp {
		nop;

		// args
		to_1;
		to_2;
		swizzle: U1;
		arg_0;
		arg_1;
		arg_2;

		// Number handling
		zx1;
		zx2;
		zx3;
		zx4;
		zx5;
		zx6;
		zx7;

		sx1;
		sx2;
		sx3;
		sx4;
		sx5;
		sx8;
		sx7;

		// Compute
		add;
		sub;
		umul;
		smul;
		udiv_mod;
		udiv;
		umod;
		assign;
		shl;
		shr;
		rotl;
		rotr;

		minu;
		mins;
		maxu;
		maxs;

		popcnt;
		first1bit;
		first1pos;
		first0bit;
		first0pos;
		last1bit;
		last1pos;
		last0bit;
		last0pos;

		set_bool: Condition;
		select: Condition;

		// Memory
		uload1;
		uload2;
		uload4;
		uload8;

		sload1;
		sload2;
		sload4;
		sload8;

		aload;
		rstore;

		store1;
		store2;
		store4;
		store8;

		lload;
		lload_last;
		lstore;

		// Control
		if: Condition;
		else;
		else_if: Condition;
		if_end;
		loop_start;
		continue;
		break;
		loop_end;
		return;
	}

	// More high-level operations that need to get lowered into machine code first.
	ENUM AbstractOp {
		prepare_call,
		arg,
		call_static,
		call_ptr,
		member_call_static,
		member_call_ptr,
		subscript,
		conditional,

		lookup_field,
		lookup_namespace_relative,
		lookup_namespace_global,
		lookup_type_in_namespace,
		lookup_value_in_namespace,
		lookup_value_relative,
		lookup_value_global,
		lookup_type_relative,
		lookup_type_global,

		nullable_pointer_type,
		nonnull_pointer_type,
		array_type,
		table_type,

		constructor,
		dynamic_cast,
		factory
	}

	StructOperand { Type: U4; Size: U4; }

	// A span of operands.
	ImmTuple {
		Fields: U2;
		Start: U4;
	}

	// Should try to stay within 8 bytes.
	UNION Operand {
	*	uninitialised;
		illegal;
		unpatchedPlaceholder;

	!	number: U8;

		/// Fully analysed values: IDs / handles to various things.
		imm_local: U4;
		imm_local_addr: U4;
		imm_local_last_use: U4;
		imm_parameter: U4;
		imm_parameter_addr: U4;
		imm_parameter_last_use: U4;

		/// For example for instantiating a template? But we do not have types as values. However, when we do SIZEOF(T[3]) or something, we do need some kind of thing for that. The execution model should be that we first typecheck everything, and that produces the actual overload resolutions and which operations to even perform. Which means the typechecker operates on types and operations, while the executor operates on values and operations. The typechecker needs to fully execute before we run the executor or code generator, probably. Especially for stuff like multi returns / OR-types, we need to know the full possibility set before we get actual actionable operations.
		imm_type: U4;
		imm_template_type: U4;
		imm_template_value: U4;
		imm_identifier: U4;
		imm_namespaceable: U4;
		imm_struct_constant; // type + a memory block
		imm_tuple: ImmTuple;

		temp_value: U4; // runtime value that is not a named local nor a compile time constant.
		temp_value_last_use: U4;

		result0: U4; // Outputs of previous instructions.
		result1: U4;
		type0: U4; // Result type of instruction output.
		type1: U4;
	}

	// Instruction buffer, intended for generation / storage.
	Instructions
	{
		Op {
			Code: MachineOp;
			Args: U1;
			ArgsStart: U2;
		}

		Ops: Op-std::Vec;
		Args: TAGGED Operand-std::Vec;


		add_0(op: MachineOp) VOID --
		{
			Ops += (op, 0, ##Args);
		}

		add_1(op: MachineOp, a0: TAGGED Operand) VOID --
		{
			Ops += (op, 1, ##Args);
			Args += a0;
		}

		add_2(op: MachineOp, a0: TAGGED Operand, a1: TAGGED Operand) VOID --
		{
			Ops += (op, 2, ##Args);
			Args += a0;
			Args += a1;
		}
	}
}