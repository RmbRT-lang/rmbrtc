INCLUDE "../src/file.rl"
INCLUDE "../identifierPool.rl"

::rlc::tok
{

	ENUM Type
	{
	*	EOF,

		identifier,
		number_literal,
		raw_literal_1,
		raw_literal_2,
		raw_literal_4,
		raw_literal_8,
		string_tick,
		string_quote,
		string_apostrophe,
		string_backtick,

	// ENUM Punctuation
		doubleQuestionMark,
		doubleColonEqual,
		doubleColon,
		colonEqual,
		colon,
		at,
		tripleDot,
		comma,
		semicolon,

		bracketOpen,
		bracketClose,
		braceOpen,
		braceClose,
		parentheseOpen,
		parentheseClose,

		dollar,
		hash,

	// ENUM VModeKeyword -- must have identical order to Class::DeclMode, parser::Abstractness
		abstract := KEYWORDS_START,
		final,
		virtual,
		override,

	//  ENUM AuxKeyword
		assert,
		bare,
		false,
		include,
		inline,
		noinit,
		null,
		number,
		sizeof,
		this,
		true,
		type,
		visit,
		void,
		and,
		or,
		stackframe,

	// ENUM FlowControlKeyword
		break,
		catch,
		continue,
		default,
		die,
		do,
		else,
		equal,
		finally,
		for,
		if,
		return,
		switch,
		throw,
		try,
		while,

	// ENUM RegionKeyword
		unknown,
		local,
		global,
		arg,
		member,
		owned,

	// parser::Class::DeclMode depends on the relative ordering of this.
	// parser::FunctionFinality depends on the relative ordering of this.
	// ENUM DeclarationKeyword
		destructor,
		enum,
		extern,
		export,
		mask,
		private,
		protected,
		public,
		static,
		tagged,
		test,
		union,

	// ENUM BuiltinType
		bool,
		char,
		s1,
		s2,
		s4,
		s8,
		sm,
		u1,
		u2,
		u4,
		u8,
		uchar,
		uint,
		um,
		int,

	// ENUM IntrinsicOperatorKeyword
		first0bit,
		last0bit,
		first1bit,
		last1bit,
		bswap,
		popcnt,
		longmul,
		longshl, // TODO: need a special operation for this that either uses the SHLD instruction if it is fast, or uses a sequence of instructions that emulates this behaviour. Note that 0-shifts have to be handled with branchless logic, or be guaranteed not to happen, as (a << 0) | (b >> 64) just turns to a | b due to the &63 shift mask. so we would need maybe: shift ?? (a << shift | b >> 64-shift) : a.
		longshr,
		prefetch_read,
		prefetch_write,
		prefetch_data,
		prefetch_code,
		code_changed,
		copy_rtti,

		// some special operations
		// saturating addition
		// It would be nicer for the implementation if we could replace them by multi-token sequences, such as: SAT_ADD U8. Then we would have far fewer tokens here. We might even split it up into SAT ADD U8, and SAT SUB U8, etc.. Though then we have more work in the expression parser phase, probably?
		sat_add_u1,
		sat_add_u2,
		sat_add_u4,
		sat_add_u8,
		sat_add_s1,
		sat_add_s2,
		sat_add_s4,
		sat_add_s8,

		sat_sub_u1,
		sat_sub_u2,
		sat_sub_u4,
		sat_sub_u8,
		sat_sub_s1,
		sat_sub_s2,
		sat_sub_s4,
		sat_sub_s8 := KEYWORDS_LAST,

	// ENUM PrefixOperator
		minusColon,
		backslash,
		exclamationMarkColon,
		tildeColon,
		tilde,
		tripleAmp,
		doubleHash,

	// ENUM PostfixOperator
		questionMark,

	// ENUM PrefixOrPostfixOperator
		exclamationMark,
		doublePlus,
		doubleMinus,

	// ENUM PrefixOrBinaryOperator
		asterisk,
		pipe,
		plus,
		minus,
		doubleAmp,
		amp,

	// ENUM BinaryOperator
		forwardSlash,
		percent,
		doublePipe,
		circumflex,
		exclamationMarkEqual,
		dotAsterisk,
		dot,
		tripleGreater,
		doubleGreater,
		minusGreaterAsterisk,
		minusGreater,
		doubleEqual,
		greaterEqual,
		greater,
		tripleLess,
		doubleLess,
		lessEqual,
		lessGreater,
		less,

	// ENUM AssignmentOperator
		plusEqual,
		minusEqual,
		asteriskEqual,
		forwardSlashEqual,
		percentEqual,
		circumflexEqual,
		doubleAmpEqual,
		ampEqual,
		doublePipeEqual,
		pipeEqual,
		tripleLessEqual,
		doubleLessEqual,
		tripleGreaterEqual,
		doubleGreaterEqual
	}

	k_token_class_table: TokenClass[TABLE tok::Type]#(
		:EOF: :EOF,

		:identifier: :Identifier,
		:number_literal: :Number,
		:raw_literal_1:  :Number,
		:raw_literal_2:  :Number,
		:raw_literal_4:  :Number,
		:raw_literal_8:  :Number,
		:string_tick:       :String,
		:string_quote:      :String,
		:string_apostrophe: :String,
		:string_backtick:   :String,

		// ENUM Punctuation
		:doubleQuestionMark: :Punctuation,
		:doubleColonEqual:   :Punctuation,
		:doubleColon:        :Punctuation,
		:colonEqual:         :Punctuation,
		:colon:              :Punctuation,
		:at:                 :Punctuation,
		:tripleDot:          :Punctuation,
		:comma:              :Punctuation,
		:semicolon:          :Punctuation,

		:bracketOpen:        :Punctuation,
		:bracketClose:       :Punctuation,
		:braceOpen:          :Punctuation,
		:braceClose:         :Punctuation,
		:parentheseOpen:     :Punctuation,
		:parentheseClose:    :Punctuation,

		:dollar:             :Punctuation,
		:hash:               :Punctuation,

		// ENUM VModeKeyword
		:abstract:   :VMode,
		:final:      :VMode,
		:virtual:    :VMode,
		:override:   :VMode,

		//  ENUM AuxKeyword
		:assert:     :AuxKeyword,
		:bare:       :AuxKeyword,
		:false:      :AuxKeyword,
		:include:    :AuxKeyword,
		:inline:     :AuxKeyword,
		:noinit:     :AuxKeyword,
		:null:       :AuxKeyword,
		:number:     :AuxKeyword,
		:sizeof:     :AuxKeyword,
		:this:       :AuxKeyword,
		:true:       :AuxKeyword,
		:type:       :AuxKeyword,
		:visit:      :AuxKeyword,
		:void:       :AuxKeyword,
		:and:        :AuxKeyword,
		:or:         :AuxKeyword,
		:stackframe: :AuxKeyword,

		// ENUM FlowControlKeyword
		:break:    :FlowControl,
		:catch:    :FlowControl,
		:continue: :FlowControl,
		:default:  :FlowControl,
		:die:      :FlowControl,
		:do:       :FlowControl,
		:else:     :FlowControl,
		:equal:    :FlowControl,
		:finally:  :FlowControl,
		:for:      :FlowControl,
		:if:       :FlowControl,
		:return:   :FlowControl,
		:switch:   :FlowControl,
		:throw:    :FlowControl,
		:try:      :FlowControl,
		:while:    :FlowControl,

		// ENUM RegionKeyword
		:unknown: :Region,
		:local:   :Region,
		:global:  :Region,
		:arg:     :Region,
		:member:  :Region,
		:owned:   :Region,

		// parser::Class::DeclMode depends on the relative ordering of this.
		// parser::FunctionFinality depends on the relative ordering of this.
		// ENUM DeclarationKeyword
		:destructor: :Declaration,
		:enum:       :Declaration,
		:extern:     :Declaration,
		:export:     :Declaration,
		:mask:       :Declaration,
		:private:    :Declaration,
		:protected:  :Declaration,
		:public:     :Declaration,
		:static:     :Declaration,
		:tagged:     :Declaration,
		:test:       :Declaration,
		:union:      :Declaration,

		// ENUM BuiltinType
		:bool:  :BuiltinType,
		:char:  :BuiltinType,
		:s1:    :BuiltinType,
		:s2:    :BuiltinType,
		:s4:    :BuiltinType,
		:s8:    :BuiltinType,
		:sm:    :BuiltinType,
		:u1:    :BuiltinType,
		:u2:    :BuiltinType,
		:u4:    :BuiltinType,
		:u8:    :BuiltinType,
		:uchar: :BuiltinType,
		:uint:  :BuiltinType,
		:um:    :BuiltinType,
		:int:   :BuiltinType,

		// ENUM IntrinsicOperatorKeyword
		:first0bit:      :IntrinsicOp,
		:last0bit:       :IntrinsicOp,
		:first1bit:      :IntrinsicOp,
		:last1bit:       :IntrinsicOp,
		:bswap:          :IntrinsicOp,
		:popcnt:         :IntrinsicOp,
		:longmul:        :IntrinsicOp,
		:longshl:        :IntrinsicOp, // TODO: need a special operation for this that either uses the SHLD instruction if it is fast, or uses a sequence of instructions that emulates this behaviour. Note that 0-shifts have to be handled with branchless logic, or be guaranteed not to happen, as (a << 0) | (b >> 64) just turns to a | b due to the &63 shift mask. so we would need maybe: shift ?? (a << shift | b >> 64-shift) : a.
		:longshr:        :IntrinsicOp,
		:prefetch_read:  :IntrinsicOp,
		:prefetch_write: :IntrinsicOp,
		:prefetch_data:  :IntrinsicOp,
		:prefetch_code:  :IntrinsicOp,
		:code_changed:   :IntrinsicOp,
		:copy_rtti:      :IntrinsicOp,

		// some special operations
		// saturating addition
		// It would be nicer for the implementation if we could replace them by multi-token sequences, such as: SAT_ADD U8. Then we would have far fewer tokens here. We might even split it up into SAT ADD U8, and SAT SUB U8, etc.. Though then we have more work in the expression parser phase, probably?
		:sat_add_u1:     :IntrinsicOp,
		:sat_add_u2:     :IntrinsicOp,
		:sat_add_u4:     :IntrinsicOp,
		:sat_add_u8:     :IntrinsicOp,
		:sat_add_s1:     :IntrinsicOp,
		:sat_add_s2:     :IntrinsicOp,
		:sat_add_s4:     :IntrinsicOp,
		:sat_add_s8:     :IntrinsicOp,

		:sat_sub_u1:     :IntrinsicOp,
		:sat_sub_u2:     :IntrinsicOp,
		:sat_sub_u4:     :IntrinsicOp,
		:sat_sub_u8:     :IntrinsicOp,
		:sat_sub_s1:     :IntrinsicOp,
		:sat_sub_s2:     :IntrinsicOp,
		:sat_sub_s4:     :IntrinsicOp,
		:sat_sub_s8:     :IntrinsicOp,

		// ENUM PrefixOperator
		:minusColon:           :PrefixOp,
		:backslash:            :PrefixOp,
		:exclamationMarkColon: :PrefixOp,
		:tildeColon:           :PrefixOp,
		:tilde:                :PrefixOp,
		:tripleAmp:            :PrefixOp,
		:doubleHash:           :PrefixOp,

		// ENUM PostfixOperator
		:questionMark: :PostfixOp,

		// ENUM PrefixOrPostfixOperator
		:exclamationMark: :PrefixOrPostfixOp,
		:doublePlus:      :PrefixOrPostfixOp,
		:doubleMinus:     :PrefixOrPostfixOp,

		// ENUM PrefixOrBinaryOperator
		:asterisk:  :PrefixOrBinaryOp,
		:pipe:      :PrefixOrBinaryOp,
		:plus:      :PrefixOrBinaryOp,
		:minus:     :PrefixOrBinaryOp,
		:doubleAmp: :PrefixOrBinaryOp,
		:amp:       :PrefixOrBinaryOp,

		// ENUM BinaryOperator
		:forwardSlash:         :BinaryOp,
		:percent:              :BinaryOp,
		:doublePipe:           :BinaryOp,
		:circumflex:           :BinaryOp,
		:exclamationMarkEqual: :BinaryOp,
		:dotAsterisk:          :BinaryOp,
		:dot:                  :BinaryOp,
		:tripleGreater:        :BinaryOp,
		:doubleGreater:        :BinaryOp,
		:minusGreaterAsterisk: :BinaryOp,
		:minusGreater:         :BinaryOp,
		:doubleEqual:          :BinaryOp,
		:greaterEqual:         :BinaryOp,
		:greater:              :BinaryOp,
		:tripleLess:           :BinaryOp,
		:doubleLess:           :BinaryOp,
		:lessEqual:            :BinaryOp,
		:lessGreater:          :BinaryOp,
		:less:                 :BinaryOp,

		// ENUM AssignmentOperator
		:plusEqual:          :AssignmentOp,
		:minusEqual:         :AssignmentOp,
		:asteriskEqual:      :AssignmentOp,
		:forwardSlashEqual:  :AssignmentOp,
		:percentEqual:       :AssignmentOp,
		:circumflexEqual:    :AssignmentOp,
		:doubleAmpEqual:     :AssignmentOp,
		:ampEqual:           :AssignmentOp,
		:doublePipeEqual:    :AssignmentOp,
		:pipeEqual:          :AssignmentOp,
		:tripleLessEqual:    :AssignmentOp,
		:doubleLessEqual:    :AssignmentOp,
		:tripleGreaterEqual: :AssignmentOp,
		:doubleGreaterEqual: :AssignmentOp
	);

	// We want to reduce the number of entries in this enum and outsource them into smaller, contextually related token enums, so that we get smaller lookup tables.
	// And especially tokens that often behave interchangeably should be grouped into the same group. That way, we can group them together better in one generic behaviour descriptor.
	// If we can keep this down to 15 or 16 entries, does this give us significant benefits anywhere? I guess we could then use a 256 buffer to look up two tokens at once? But it would only really work in aligned pairs or something, so that's not that useful. Or maybe we could look up more tokens than that at once using just a shift and a mask, without multiplying and multiple reads. But then again, what use are 3 or 4 tokens? We only know what we really want when we write the parser, and potentially when we write the IR, and the codegen.

	ENUM StringType {
		StringQuote, // Keep order in sync with [Tokeniser::Case].
		StringApostrophe,
		StringBacktick,
		StringTick
	}

	ENUM NumberType {
		Normal,
		RawLiteral_1,
		RawLiteral_2,
		RawLiteral_4,
		RawLiteral_8
	}

	ENUM TokenClass {
		EOF,
		Identifier,
		Number,
		String,
		Punctuation,
		VMode,
		FlowControl,
		AuxKeyword,
		Region,
		Declaration,
		BuiltinType,
		IntrinsicOp,
		PrefixOp,
		PostfixOp,
		PrefixOrPostfixOp,
		PrefixOrBinaryOp,
		BinaryOp,
		AssignmentOp
	}


	IdPayload {
		Global: rlc::Identifier;
		FileLocal: rlc::FileLocalIdentifier;
	}

	UNION Payload {
		Identifier: IdPayload;
		ExtPayload: U4;
	}

	NameOfEnum {
		Name: CHAR#[];
		[T] THIS(enum: T! #&) VOID -- {
			TYPE SWITCH STATIC(enum)
			{
			U2: Name := "Not an enum";
			Identifier: Name := "Not an enum";
			tok::NumberType: "Number";
			DEFAULT: Name := <CHAR#*>(enum)[];
			}
		}
	}
	name(type: Type #&) CHAR#[#]
	{
		= std::str::enum(type);
	}

	StringPayload { Start: U4; Length: U4; }

	UNION ExtendedPayload {
		Number: U8;
		String: StringPayload;
	}

	Token
	{
		Type: tok::Type;
		Payload: tok::Payload;
		Length: src::Size;
		Position: src::Position;
		hasExtPayload: BOOL;
		ExtPayload: tok::ExtendedPayload;

		# at() WHERE -- := Position.at();
		# contents() CHAR#[#] :=
			<src::Span>(Position.byte(), Length).contents(Position.file());

		{...};

		:EOF{}: Type(:EOF) {}
	}
}