::rlc::compiler::exec
{
	ENUM Op {
		add,
		subtract,
		negate,
		multiply,
		divide
	}

	k_operand_arity: {U1,U1}[TABLE Op](
		:add(2, 2),
		:subtract(2, 2),
		:negate(1, 1),
		:multiply(2, 2),
		:divide(2, 2)
	);

	NameValue {
		Global: Identifier;
		FileLocal: FileLocalIdentifier;
	}

	// Semantics: untyped (literal and sums of literals, etc.) numbers can be mixed in an operation. At compile time, it is allowed to say 255 + -1, as it will treat them as arbitrarily large numbers, and the sign of the resulting value dictates the signededness of the resulting type. As soon as a value has an explicitly assigned type (such as variables), mixing both types in an operation is illegal, and a manual cast is required. If we have a strongly typed number and a literal/untyped number, then the literal is converted into the strong type. If a literal is converted to a signed number due to this, and that conversion would result in an overflow or underflow, then this is a compile error. For conversion to unsigned values, this is ignored.
	Integer {
		Value: U8;
		Sign: BOOL;
		Typed: BOOL;
	}
	UNION Value {
		Number: Integer;
		Double: DOUBLE;
		String;
		Tuple;
		GlobalVariable: GlobalVariable *;
		TemplateArgument: TemplateDecl *;
	}
	ExpressionExecVisitor {
		ValueStack: TAGGED Value -std::Vec;

		number(v: U8) VOID { ValueStack += :UnsignedNumber(v); }
		operator(op: Op, operands: U4) VOID
		{
			ASSERT(operands >= k_operand_arity[op].(0));
			IF(k_operand_arity[op].(1))
				ASSERT(operands <= k_operand_arity[op].(1));

			SWITCH(op)
			{
			:add: {
				lhs ::= ValueStack[##ValueStack-2];
				rhs ::= ValueStack[##ValueStack-1];

				ASSERT(lhs.(0) == :Number);
				ASSERT(rhs.(0) == :Number);

				result_v ::= lhs.(1).Number.Value + rhs.(1).Number.Value;
				result_t: ENUM Value (NOINIT);

				sign: U1 := U1 lhs.(1).Number.Sign << 1; // 0b10
				sign |= U1 rhs.(1).Number.Sign; // 0b01

				IF((lhs.(1).Number.Sign  != rhs.(1).Number.Sign)
				&& (lhs.(1).Number.Typed && rhs.(1).Number.Typed))
				{
					fail("strongly-typed mixed-type operations are forbidden");
				}

				SWITCH(sign)
				{ // 0bLR
				0b11:
				{
					// Semantics: In compiled mode, we do not detect this case. But in compile-time or interpreted execution, signed underflows/overflows are an error. It is illegal, but not prevented in compiled mode.
					IF(S8 result > S8 lhs.(1).Number.Value)
						fail("underflow");
					result_t := :SignedNumber;
				}
				0b10:
				{
					rhs_msb ::= rhs.(1).Number.Value < 0;
					IF(rhs_msb)
						result_t := :UnsignedNumber;
					ELSE
						result_t := S8 result < 0 ?? :SignedNumber : :UnsignedNumber;
				}
				0b01:
				{
					lhs_msb ::= lhs.(1).Number.Value < 0;
					IF(lhs_msb)
						result_t := :UnsignedNumber;
					ELSE
						result_t := S8 result < 0 ?? :SignedNumber : :UnsignedNumber;
				}
				0b00:
				{
					// TODO: decide whether we want to detect whether we had an overflow during compile time execution when two "signed" constant variables got added, but both were positive.
					// Because we want to detect signed overflows, but want want to explicitly wrap / ignore unsigned overflows.
					result_t := :UnsignedNumber;
				}
				}
			}
			}
		}
	}
}