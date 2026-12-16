::rlc::tok
{
	UNION SpecialStorage { Word: U4; Chars: CHAR[4]; }

	specials_list: {CHAR#[#], tok::Type}[?](
		("+=", :plusEqual),
		("++", :doublePlus),
		("+", :plus),

		("-=", :minusEqual),
		("-:", :minusColon),
		("--", :doubleMinus),
		("->*", :minusGreaterAsterisk),
		("->", :minusGreater),
		("-", :minus),

		("*=", :asteriskEqual),
		("*", :asterisk),

		("\\", :backslash),

		("/=", :forwardSlashEqual),
		("/", :forwardSlash),

		("%=", :percentEqual),
		("%", :percent),

		("!=", :exclamationMarkEqual),
		("!:", :exclamationMarkColon),
		("!", :exclamationMark),

		("^=", :circumflexEqual),
		("^", :circumflex),

		("~:", :tildeColon),
		("~", :tilde),

		("&&&", :tripleAmp),
		("&&=", :doubleAmpEqual),
		("&&", :doubleAmp),
		("&=", :ampEqual),
		("&", :amp),

		("||=", :doublePipeEqual),
		("||", :doublePipe),
		("|=", :pipeEqual),
		("|", :pipe),

		("?""?", :doubleQuestionMark),
		("?", :questionMark),

		("::=", :doubleColonEqual),
		(":=", :colonEqual),
		("::", :doubleColon),
		(":", :colon),

		("@", :at),

		("...", :tripleDot),
		(".*", :dotAsterisk),
		(".", :dot),

		
		("==", :doubleEqual),
		//("=>", :equalGreater),
		("=", :equal),

		// single-char groups, receiving acceleration.
		(",", :comma),
		(";", :semicolon),
		("[", :bracketOpen),
		("]", :bracketClose),
		("{", :braceOpen),
		("}", :braceClose),
		("(", :parentheseOpen),
		(")", :parentheseClose),
		("$", :dollar),

		("<<<=", :tripleLessEqual),
		("<<<", :tripleLess),
		("<<=", :doubleLessEqual),
		("<<", :doubleLess),
		("<=", :lessEqual),
		("<>", :lessGreater),
		//("<-", :lessMinus),
		("<", :less),

		(">>>=", :tripleGreaterEqual),
		(">>>", :tripleGreater),
		(">>=", :doubleGreaterEqual),
		(">>", :doubleGreater),
		(">=", :greaterEqual),
		(">", :greater),

		("##", :doubleHash),
		("#", :hash)
	);

	specials_storage: {U4, U4, tok::Type}[##specials_list] (NOINIT);
	specials_lut:     {U4, U4, tok::Type}#[#][128]         (NOINIT);
	single_char_specials: tok::Type[128] (NOINIT);

	init_specials_lut() VOID
	{
		ASSERT(##specials_storage == ##specials_list);
		specials_lut := (NULL);
		single_char_specials := :EOF;

		start: U1 := 0;
		startc: UCHAR := specials_list[0].(0)[0];

		FOR(specials_list)
		{
			storage: SpecialStorage := :Word(0);
			string ::= IT.(0);
			enum ::= IT.(1);
			FOR(i ::= 0; i < ##string; i++)
				storage.Chars[i] := string[i];

			specials_storage[IOTA].(0) := storage.Word;
			specials_storage[IOTA].(1) := <U4>(0xFFFFFFFF) >> (32 - 8 * ##string);
			specials_storage[IOTA].(2) := enum;

			IF(startc != string[0]) {
				specials_lut[startc] := specials_storage[FROM start UNTIL IOTA];
				start := IOTA;
				startc := string[0];
			}
		}
		specials_lut[startc] := specials_storage[FROM start];

		FOR(specials_lut)
			IF(##IT == 1)
				single_char_specials[IOTA] := IT[0].(2);
	}
}