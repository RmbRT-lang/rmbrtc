INCLUDE "../stackframe.rl"
INCLUDE "../registers.rl"

(/ Eigenschaften unseres generators:

1. Für normale funktionen benutzen wir einen normalen linearen allokator mit reset bei scopes oder nach statements. Für Koroutinen und rekursives nehmen wir eine andere methode, die komprimiert.
2. Wir gucken uns an, welche instruktion welche register benötigt, und versuchen dann, die werte direkt schon in die richtigen register zu packen, damit sie nicht migrieren müssen. Dabei wäre es am besten, eine art constraint maske zu haben.
	1. Register LRU cache.
	2. Register swaps (XCHG) können theoretisch benutzt werden statt spills, wenn es nur um migrationen geht. Aber es könnte schwer sein, das in SIMD branchless abzubilden.
3. Instruktionen werden erst mal in eine Zwischenrepräsentation gepackt, die dann mgl. in einem zweiten Durchlauf zu Bytecode umgewandelt werden.
4. Der IR optimierer sollte pro backend sein, damit er genau weiß, was zu tun ist. Der kann dann auch prüfen, was zu tun ist, wenn SIMD / alignment etc. benutzt wird. Das richtige interleaving, die richtige anzahl von cache misses in flight, usw. D.h., der Codegenerator spielt noch in den Typchecker mit rein.
5. Was ist mit codegenerierung für inlinebare funktionen? Idealerweise geht da nur optional noch mal ein optimierer drüber, aber der code sollte alle mögliche arbeit schon vorher erledigt haben, sodass nur noch mal etwas scheduling oder so optimiert wird, oder noch mal vereinfachung, wenn nötig. Wobei das optional wäre, bzw. erst bei -O1 oder -O2 oder so. /)
::rlc::codegen::x86::o0 Generator {
	Stack: BumpStackFrame;
	Registers: RegFile;
	Code: RAW[];
}

// We first generate 
::rlc::codegen::x86::o0 generate(ir0: ir::Instructions #&, g: Generator) Generator {

	STATIC k_operation_expects_immediate: BOOL[TABLE MachineOp](
		:lload;
		:lload_last;
		:lstore;
	);

	// Tracking results makes little sense, because we do not compute them.
	// What exactly is the goal of this? Do we want to eliminate register moves? Do we want to reuse constants? 
	results: TAGGED Operand[2] (:illegal);
	args: TAGGED Operand[3] (:uninitialised);

	// First analyse and convert the instruction stream.
	// This should be branchless, and interleaved via OoO, so that it can run with only a few cycles per operation.
	FOR(ir0.Ops!)
	{

		arg0 ::= IT.Args >= 1 ?? ir0.Args![IT.ArgsStart] : <TAGGED Operand>(:result0);
		arg1 ::= IT.Args >= 2 ?? ir0.Args![IT.ArgsStart + 1] : <TAGGED Operand>(:result1);
		arg2 ::= IT.Args == 3 ?? ir0.Args![IT.ArgsStart + 2] : <TAGGED Operand>(:arg2); // or inactive arg2, depending on instruction type.

		// The kind of operation.
		opType ::= k_optypes[IT.Code];

		// Check supplied arguments against operation type.

		// Get the shape of the operation. (such as: immediates, number of args, address modes, input and output arrangements, etc.)
		opShape ::= k_opShapes[opType][arg0.(0), arg1.(0), arg2.(0)];

		ASSERT(opShape != :invalid);

		// Retrieve the actual opcode we want to write.
		x86Op ::= k_ops[IT.Code][opShape];

		// Store it.
		store_op(x86Op, arg0.Raw, arg1.Raw, arg2.Raw);

		// Do post-processing to prepare outputs as inputs for next operation? We do not want to have a dependency chain between instructions, though.
		/// It might be better to do something else, such as a separate pass. Or maybe, we do not need any post-processing, after all. Maybe what we really want here is to have a pass that looks at the shapes of each operation, and then looks up the relationship between two neighbouring operations.
	}

	// Produce the actual bytecode.
	// This should also be branchless, so that it can run with few cycles per operation.
	FOR(stored_ops)
	{
		g.print_op(IT);
	}

	= g;
}