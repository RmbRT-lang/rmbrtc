::rlc::compiler
{
	// This is just a sketch for documentation, we do not actually use this type.
	(/ We might need multiple visitors simultaneously when parsing an expression. Consider the following:
		- a + *<U8 *>(b): U8 * is a type
		- a + SIZEOF(# f()): f() is an expression, but does not generate code, as it is not executed. It is only type-checked. If we were to pass it into a normal codegen visitor, that would generate a function call before witnessing the SIZEOF operation. This means, when we encounter SIZEOF, we want to call into a different visitor that only typechecks, and then directly emit the size.
		- [# W*H]f(): W*H needs compile-time execution and should not generate any code. The result.

		- [ ] f(x): if f is compile-time evaluatable, and x is a compile-time constant, we might want to directly evaluate f instead of generating the code for its invocation. But who is responsible for this decision?

		- constructors of global variables have to be compile-time evaluated, because we do not want arbitrary pre-main() code execution. But that's not a concern of the expression parser.

	We do: feed reverse polish notation into the visitor via function calls.
		v.number(5); v.value_name(x); v.operator(+);

	Reverse polish notation:   5 x +
	
	Parse tree:
		+
	  /   \
	5       x

		/)
	MASK Visitor {
		double_number(DOUBLE) VOID;
		float_number(SINGLE) VOID;
		number(U8) VOID;
		string(:String) VOID;

		tuple_expression(fields: Value[#]) VOID;

		// a.name, a->name, etc.
		field_or_function_name(Identifier, FileLocalIdentifier) VOID;
		// name, lookup local variables, members, and then namespace entries.
		value_name(Identifier, FileLocalIdentifier) VOID;
		// outer::name, use GlobalToFileDeclLUT if outer is a MemberScope instead of a namespace.
		inner_value_name(Identifier) VOID;
		// ::name
		rootscope_value_name(Identifier) VOID;
		// Type, lookup member types, then namespace entries
		type_name(Identifier, FileLocalIdentifier) VOID;
		// outer::Type
		inner_type_name(Identifier) VOID;
		// ::Type
		rootscope_type_name(Identifier) VOID;

		// scope::
		on_scope_name(Identifier) VOID;
		// outer::scope::
		inner_scope_name(Identifier) VOID;
		// ::scope::
		rootscope_scope_name(Identifier) VOID;

		// namespace::variable + 5
		operator(Op, operands: U4) VOID;
	}

	ENUM PrecedenceGroup {
	*?	nil, // empty expression, starting state
		atom, // atom (literal, identifier, parentheses)
		bind,
		multiply,
		shift,
		add,
		bitAnd,
		bitXor,
		bitOr,
		comparison,
		logAnd,
		logOr,
		ternary, // 3 arguments, although technically, only two are evaluated. Still, we might need to store more information here. Or maybe not? The stack only really exists inside the parse function, and is not permanent state. It could simply live inside the callstack.
		stream,
		assignment // right-associative, meaning, we need to keep track of a list of values, although this is rarely used.
	}

	// This is for making token lookup tables for parse_expression() below.
	// Example: (:memberAccess, 3), for the 4th type of member access operation.
	// We want to use tables of this so that we can have compact switch statements while also having a single, flat token enum instead of nested token types. A lookup table for this will be as large as the global token enum, with each cell taking up 2 bytes. This should be acceptable, because we only have very few instances where we need such a lookup table, and it should lead to much smaller code size in the hot loops.
	[Enum] TokenClassification {
		Raw: U2;

		{};
		{c: Enum, i: U2} --: Raw := U2 c | i*128;

		# class() Enum -- := Raw % 128;
		# index() U2 -- := Raw / 128;
	}

	[Visitor] ExpressionParser {
		// A parsed argument, in a format the visitor needs. Can also just be empty.
		TYPE Value := Visitor::Value+;

		ENUM PrefixClass {
			identifier,
			rootSymbol,
			operator,
			parentheseOpen,
			prefix,
			prefixMnemonic,
			cast,
			builtinTypeCast,
			factory
		}
		ENUM PostfixClass {
			memberAccess,
			postfix,
			binary,
			ternaryStart,
			ternaryResume,
			call,
			subscript,
			terminator
		}

		STATIC k_prefix_operator_classification:
			[PrefixClass]TokenClassification[TABLE tok::TokenType];
		STATIC k_postfix_operator_classification:
			[PostfixClass]TokenClassification[TABLE tok::TokenType];

		(/ All expressions are evaluated left-to-right, even chained assignments. However, chained assignments are right-associative. All other binary operators are left-associative and therefore do not need a dynamic queue. A fixed-capacity array suffices. The edge-case of chained assignments has to be handled separately, perhaps via recursion.

		When parsing, we call into the visitor to emit/process the expression we parsed, rather than returning a tree structure. This allows us to trivially emit flat representations.

		The vectors below are shared during recursion and across parse calls as reused temporary buffers. /)
		Operations: Op-std::Vec;
		Operands: Value-std::Vec;

		// NOTE: destructuring variable declarations (  (a, b) ::= f();  ) need to be tested before trying to parse as expression. So the statement parser needs to look ahead / reset when it does not encounter '::=', and then retry as expression. Note that this only applies to statements starting with '('.

		// The visitor can be 2-phase: one type-checker and one code generator.
		[TypeParser; ExecParser]parse_expression(
			v: Visitor! &,
			type: TypeParser! &,
			exec: ExecParser! &) Visitor::Value+
		{
			lhsPresent: U8; // PrecedenceGroup::FLAGS
			lhs: Visitor::Value+[###PrecedenceGroup] (BARE); // Technically, this can live on the callstack directly as a local variable. The only reason we want an array is so that we do not need recursive descent through the precedence tiers when parsing an expression, but can instead construct it bottom-up by simply knowing which tier of expression an operator token belongs to.

			precedence: PrecedenceGroup := :nil;

			FOR[expression](;;)
			{
				// Part 1: parse the prefix
				FOR[prefix_atom](;;)
				{
					tok ::= look();
					class ::= k_prefix_operator_classification[tok];
					SWITCH(class.class())
					{
					:identifier: { parse_identifier(v); BREAK [prefix_atom]; }
					:rootSymbol: { parse_root_symbol(v); BREAK [prefix_atom]; }
					:operator: {
						Operations += <UnaryOperator>(class.index());
					}
					:prefixMnemonic: {
						Operations += <UnaryOperator>(class.index());
						BREAK [prefix_atom];
					}
					:parentheseOpen: {
						next();
						x ::= parse_expression(v, type, exec);
						IF(consume(:parentheseClose)) lhs[:atom] := x;
						ELSE
						{
							start ::= ##Operands;
							Operands += x;
							WHILE(consume(:comma))
							{
								Operands += parse_expression(v);
							}
							p.expect(:parentheseClose);

							lhs[:atom] := v.tuple_expression(Operands![FROM start]);
							Operands.truncate(start);
						}

						BREAK [prefix_atom];
					}
					}
				}
				precedence := :atom;

				non_postifx_operator: Op := :none;
				non_postfix_operation_precedence: PrecedenceGroup;

				FOR[postfix_atom](;;)
				{
					tok ::= look();

					SWITCH(k_postfix_operator_type[tok])
					{
					:memberAccess: { // . or ->
						next();
						IF(member ::= p.consume_p(:identifier))
						{
							v.field_or_function_name(
								member->Identifier,
								p.last_payload().Identifier.FileLocal);

							CONTINUE [postfix_atom];
						} ELSE SWITCH(p.look())
						{
						:braceOpen: { // .{  or  ->{
							start ::= ##Operands;

							IF!(p.consume_s(:Punctuation(:braceClose)))
							{
								DO() Operands += parse_expression(v, type, exec);
									WHILE(p.consume_s(:Punctuation(:comma)))
								p.expect_s(:Punctuation(:baceClose));
							}

							lhs[precedence := :atom] := v.constructor(Operands![FROM start]);
							Operands.truncate(start);
						}
						:asterisk: { // .* or ->*
							non_postifx_operator := :bind_member_function;
							non_postfix_operation_precedence := :bind;
							BREAK [postfix_atom];
						}
						:parentheseOpen: { DIE; }
						}
					}
					:postfixOperator: {
						next();

						lhs := v.unary(k_postifx_operator[tok], lhs);
						CONTINUE [postfix_atom];
					}
					:binaryOperatorLeftAssoc: {
						next();

						non_postifx_operator := binary_op;
						BREAK [postfix_atom];
					}
					:binaryOperatorRightAssoc: {
						next();

						ASSERT(non_postfix_operation_precedence == :assignment);
						rhs ::= parse_expression(v, type, exec);
						v.operator(k_postfix_operator[tok], 2);
						BREAK [postfix_atom];
					}
					:ternaryOperatorStart: {
						next();

						FOR[visit_prefix_ops](Operations!) v.operator(IT, 1);
						v.ternary_then();
						then ::= parse_expression(v, type, exec);
						v.ternary_else();
						p.expect_s(:Punctuation(:colon));
						else ::= parse_expression(v, type, exec);
						v.ternary_end();
						BREAK [postfix_atom];
					}
					:call: {
						next();

						start ::= ##Operands;
						IF!(p.consume_s(:Punctuation(:parentheseClose)))
						{
							DO()
							{
								Operands += parse_expression(v, type, exec);
							} WHILE(!p.consume_s(:Punctuation(:comma)))
							p.expect_s(:Punctuation(:parentheseClose));
						}

						lhs[precedence := :atom] := v.call(Operands[FROM start]);
						Operands.truncate(start);
					}
					:subscript: { // [
						next();

						class ::= k_subscript_operator_classify[look()];
						SWITCH(class.type())
						{
						:bounded_slice: {
							p.expect_s(:Punctuation(:hash));
							p.expect_s(:Punctuation(:bracketClose));
							lhs := v.unary(:bounded_slice, lhs); // [#]
						}
						:unbounded_slice: {
							p.expect_s(:Punctuation(:bracketClose));
							lhs := v.unary(:unbounded_slice, lhs); // []
						}
						:range_start_kw: { // [FROM x TO y] or [FROM x] etc.
							next();
							range_start_type ::= class.value();

							range_start ::= parse_expression(v, type, exec);

							range_end_type ::= k_subscript_operator_classify[look()];
							IF(range_end_type.type() == :range_end_kw)
							{ // [FROM x TO y]
								next();

								range_end ::= parse_expression(v, type, exec);
								v.slice_range_start_end(range_start_type, range_end_type, lhs, range_start, range_end);
							} ELSE
							{ // [FROM x]
								range_end ::= parse_expression(v, type, exec);
								p.expect_s(:Punctuation(:bracketClose));
								v.slice_range_start(range_start_type.value(), lhs, range_end);
							}
						}
						:range_end_kw: { // [TO x], [UNTIL x], etc.
							next();
							range_end_type ::= class.value();
							range_end ::= parse_expression(v, type, exec);
							v.slice_range_end(range_end_type, lhs, range_end);
						}
						}
					}
					:end_of_expression: BREAK [expression];
					}

					FOR[visit_prefix_ops](Operations!) lhs := v.unary(IT, lhs);

					IF(non_postifx_operator)
					{
						IF(non_postfix_operation_precedence >= precedence)
						{
							flush_all_operations(non_postfix_operation_precedence);
						}
					}
				}
			}

			= lhs;
		}
	}
}



(/ Expression precedences:

	BSWAP *x++ = BSWAP (* (x++) )

	Do we want to have different precedence for named vs symbol operators? Like, should there be a prefix symbol operator that can take a binary operator expression as operand without parentheses? And what about LONGMUL, etc.? Do we want this:
		LONGDIV a:b, c
	Or:
		LONGDIV(a,b,c)

	Or:
		SWITCH a, b:c
		SWITCH(a) b:c
		SWITCH(a, b, c)

	And how do we access LONGMUL's result?

		(LONGMUL a, b).(0) ?
	Or do we just say:
		hi:lo ::= LONGMUL a, b;

			One a side note:  x := .(0) LONGMUL a, b  could be a great prefix operation, just like a postfix \ deref operation would be good sometimes.

	It seems to me like having the a:b syntax to express a pair is highly profitable. It can be used for hi:lo, but also for key:value. One problem is that this clashes with name:type variable declarations. We could have:

		1.) hi:lo ::= ...
	for declarations, and

		2.) hi:lo := ...
	for assignments (binding / destructuring). 1.) would currently not clash, but would complicate the parser, as we would have to check whether it is followed by ::= or not, as otherwise, it would be a variable declaration. And 2.) is completely indistinguishable from a variable declaration.

	This is actually related to the problem of doing a destructuring variable declaration:

	(a,b,c) ::= ...

	We could introduce a LET keyword, solving this issue of paired / destructuring declarations:

		1.) LET hi:lo ::= ... (declaration)
		2.) LET hi:lo := ... (assignment)
		3.) LET (a,b,c) ::= ... (declaration)
		4.) LET (a,b,c) := ... (assignment)
		5.) (a,b,c) := ... (assignment)

	We would only be able to distinguish 1.) and 2.) when we get to the := or ::=. Additionally, we have no way of giving it a type, unless we somehow extend the syntax to something like:

		6.) LET hi:lo IS U8:U8; (declaration)
	I do not think this is a good idea. I think a:b is still a great syntax, but we need to make it work with the existing variable syntax, which I think should not be changed, as it is very clean.

	Actually, we would not even need LONGDIV as a keyword, we could just say:
		
		hi:lo / n
	This would be good. However, we would still need LONGMUL as a prefix operation that produces a hi:lo pair.

	We could say that we have to write:

		7.)  (a:b) := ...
		8.)  (a:b) ::= ...
		9.)  (a:b): U8:BOOL := LONGADD x, y;
		10.) (a:b:c) := ...

	The parentheses are only required for when we use it as the left hand side of a statement expression. So we would not need it here:

		11.) x := a:b / c;
	This way, we definitely know that we are in a destructuring expression. However, we have the problem that something like this:

		12.) (a:b.x) := ...
	would have to wait until it sees the '.' to decide that   b   is not a new variable name, but an expression. And that would retroactively decide that   a   is an expression, too. However, we could allow this:

		13.) ($a:b.x) := ...
		14.) ($key:$value) := ...
	When we encounter a  $  in such an expression, it would declare a new variable, whereas without the  $, we would interpret it as an expression. Then, we could even do stuff like this:

		15.) ($key:$) ::= ...
	To only extract one component and ignore the other. This would also make highlighting really easy, as we would immediately know that  key  is a new variable being declared. Or we could use  *  as the indicator for ignoring a value:

		16.) ($key:*) ::= ...

	It also seems like having an ASM-style prefix operation that takes a comma-separated list of operands is beneficial. However, this clashes with function call syntax:

		f(a, LONGMUL a, b, c)
	should be
		1.) f(a, (LONGMUL a, b), c)
	or
		2.) f(a, LONGMUL(a,b), c).

	Either we enforce 1.), lisp-style, or we say that if such an operator is followed by '(', it turns into function-style syntax.

	We could also instead remove the parentheses and use   LET   again:

		LET $key:$value ::= ...

	That way, we do not require parentheses, but also lose the ability to declare types on the binding, unless we also added   IS   or something, which sucks.

	Additionally, we could modify tuple types to differentiate between   :   and   ,   as separators, so that   (a,b) / c   is invalid, but   (a:b) / c   is valid, or   ($q:$r) ::= a /% b   is invalid, but ($q, $r) ::= a /% b   is valid.

	This gives us the types:

		{U8:U8}
	for pairs, and:
		{U8,U8}
	for tuples.


	So, the final syntax is:

		($decl,expr,$) ::= ...
		($decl:expr:$) ::= ...
	for auto-decl,

		($decl,expr,$): {U8,$,$} := ...
		($decl:expr:$): {U8:$:$} := ...
		($a,expr,$b:$c): {U8,$,?:?} := ...
	for sparse, typed decl (only new values need their type specified), and

		x := hi:lo / n
		f(hi:lo, (a,b,c))
	for in-expression use.

	Or, maybe we change how variable declarations work and change the   :   to something else, then we could drop the parentheses entirely.

		a.: INT := 5
		f(x.: INT, y.: INT) .: INT
	would be reasonable, or maybe:

		a=> INT := 5;
		f(x=> INT, y=> INT) => INT,
	although, this kind of sucks, because   =>   is visually so bulky and attention-grabbing, when it should be a lightweight separator.

		a: INT := 5;
		a.: INT := 5;
		a:. INT := 5;
		a : INT := 5;
		a .: INT := 5;
		a :. INT := 5;
		a -: INT := 5;
		a :- INT := 5;

		a.. INT := 5;
		a .. INT := 5;
		a..INT := 5;
		a.:INT := 5;
		a:.INT := 5;
	Although   ..   is the least bulky, it is too confusing, because it looks too much like   ...   and suggests some kind of list expansion or something.   :.   and   .:   are the least intrusive, but   .:   is more pleasant.

	Then, we could just say:

		$a:$b:$c .: U8:U8:U8 := ...
	
	The question is: does this justify the type system complexity of having T:T:T != {T,T,T}, and will we use the a:b notation so heavily that it warrants the change to .: for variable declarations? And the $hi:$lo ::= ... is a bit distracting, because the $ is so bulky.

	But this would also allow us to make functions like this:

		f(a.:INT : b.:INT) ...
		f(a:b);

		register(d, key:value, key:value, FALSE);
		register(d, "name":x, "age":y, FALSE);
	Although those could also just be a single argument:

		f(x.: INT:INT) ...
		f(1:0);

	I hate the .: thing. I want to keep   name: Type   declarations for variables.

	So let's go back to:

		(a:b) ::= ...
		(a:b): T:T := ...
	Or maybe:

		($a:$b) ::= ...
		($a, $b:$c) ::= ...
		(hi:lo) := ...

	These are only allowed in outermost parenthese expressions that are the left hand side of a statement. That way, we do have some ambiguity, but if we say that   name: Type   has strict precedence over this, then it should be fine.

	We could even do stuff like this: TYPE(X):value
/)