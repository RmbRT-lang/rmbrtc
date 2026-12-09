INCLUDE 'std/vector'
INCLUDE "../../ir/ir.rl"
INCLUDE "temporaries.rl"
INCLUDE "o0/generator.rl"

::rlc::ir TEST "test" {

	insts: Instructions;
	insts.add_1(:aload, 1);
	insts.add_0(:to_1); insts.add_2(:umul, :result0, 5);
	insts.add_1(:aload, 0);
	insts.add_0(:rstore);
	insts.add_1(:return, 2);

	code: U1-std::Vec(1024);
	g: rlc::codegen::x86::o0::Generator;
	g.Code := code.mdata()[];
	g := rlc::codedgen::x86::o0::generate(insts, g);
}