INCLUDE "opcodes.rl"

::rlc::codegen::x86::bs {
	Function {
		Address: U4;
		FirstOutCall: U4;
		FirstInternCall: U4;
		OutCallCount: U2;
		InternCallCount: U2;
	}

	ExternCall {
		Location: U4;
		Function: U4;
	}

	InternCall {
		Location: U4;
		Function: U4;
	}

	// The program as it is being generated, accumulating information of holes that need to be patched.
	Program {
		Functions: Function-std::Vec;
		InternCalls: InternCall-std::Vec;
		ExtCalls: ExternCall-std::Vec;

		ActiveFunctionStart: U4;
		Gen: dumb::Generator;

		Code: RAW-std::Vec;
	}
}