INCLUDE "../tokeniser/tokeniser.rl"
::rlc::ast TYPE LocalPosition := U2;
::rlc::parser
{
	Parser
	{
		// TODO: we mostly only really want the payload for numbers and identifiers, but we do not want it when skipping over stuff in the pre-parser. Almost every other token is either an identifier or number, with the rest being punctuation. So we could get a 50% compression by only emitting a payload for non-punctuation tokens, at the cost of needing an accelerator structure (~2 bits per token): {Start: U4; Bits: U4;}[], with Start denoting the starting index, and Bits being a bitmask of the tokens that have a payload, in a group of 32 tokens. To get the payload index, check Chunk[i/32].Start + POPCNT (Chunk[i/32].Bits & FLAG(i&31)-1). The only change in critical path here is actually the POPCNT and addition, so it should be only a few cycles of difference. We could also get down to 1.5 bits overhead per token by using U8, and having one chunk cover 64 tokens instead of 32.
		// Although we then have indirection, rather than directly accessing the data, it should not cause too many problems, as that should not be a critical path, and can execute while we stall on something else. So the savings in memory bandwidth from that would be 3.25:5, or 35% saved. Could be worth it, maybe, but also adds other latencies and code size. But especially during the preparse, it would massively reduce the token footprint to mostly just 1 byte, with the occasional lookup for an identifier.
		Type: tok::Type[]; // hot iterator

		Token: U4;
		Payloads: tok::Payload[]; // [Token]
		Positions: tok::Position[]; // [Token]

		ExtPayloads: tok::ExtendedPayload[#];
		File: src::File;

		{tokens: tok::FileTokenView #&, file: src::File}:
			Type := tokens.Types![],
			Payloads := tokens.Payloads![],
			Positions := tokens.Positions![],
			ExtPayloads := tokens.ExtPayloads![FOR tokens.ExtPayloadCount],
			File := file,
			Ctx := NULL;

		# progress() U4 -- := Token;
		# eof() BOOL -- := type() == :EOF;

		# match(i: U1, type: tok::Type) BOOL --
			:= Type[i] == type;
		# match_class(i: U1, type: tok::TokenClass) BOOL --
			:= tok::k_token_class_table[Type[i]] == type;			
		# match_2(t1: tok::Type, t2: tok::Type) BOOL --
			:= match(0, t1) && match(1, t2);


		expect(type: tok::Type) tok::Payload --
		{
			p ::= payload();
			IF!(consume(type)) THIS.fail("expected ", std::str::enum(type));
			= p;
		}

		ext_payload_expect(type: tok::Type) tok::ExtendedPayload --
			:= ext_payload(expect(type).ExtPayload);

		payload_consume(type: tok::Type) tok::Payload * --
		{
			matches ::= match(0, type);
			ret ::= &Payloads[Token];
			ret := matches ?? ret : NULL;
			Type += matches;
			Token += matches;
			= ret;
		}

		last_payload() tok::Payload -- := Payloads[Token-1];

		ext_payload(i: U4) tok::ExtendedPayload -- := ExtPayloads[i];

		pos_consume(type: tok::Type) src::Position * --
		{
			matches ::= match(0, type);
			ret ::= &Positions[Token].Pos;
			ret := matches ?? ret : NULL;
			Type += matches;
			Token += matches;
			= ret;
		}

		consume(type: tok::Type) BOOL --
		{
			matches ::= match(0, type);
			Type += matches;
			Token += matches;
			= matches;
		}

		consume_class(c: tok::TokenClass) BOOL --
		{
			matches ::= match_class(0, c);
			Type += matches;
			Token += matches;
			= matches;
		}

		consume_2(t0: tok::Type, t1: tok::Type) BOOL --
		{
			match ::= match_2(t0, t1);
			Type += match * 2;
			Token += match * 2;
			= match;
		}

		skip_braces() VOID --
		{
			IF(!match(0, :braceOpen))
				fail("Expected braces");
			skip_nesting();
		}
		skip_parentheses() VOID --
		{
			IF(!match(0, :parentheseOpen))
				fail("Expected parentheses");
			skip_nesting();
		}

		skip_nesting() VOID -- {
			skip_nesting_until_after_mask(~0);
		}

		skip_nesting_until_after_mask(delim_mask: U4) tok::Type
		{
			open_mask  ::= tok::Type::FLAGS(:parentheseOpen,  :braceOpen,  :bracketOpen);
			close_mask ::= tok::Type::FLAGS(:parentheseClose, :braceClose, :bracketClose);

			IF((close_mask >> U4 type()) & (U4 type() < 64))
				fail("expected nesting to be opened here.");

			start ::= progress();

			PREFETCH_READ (<RAW*>(&Type[0]) + CACHELINE);
			PREFETCH_READ (<RAW*>(&Type[0]) + 2*CACHELINE);
			PREFETCH_READ (<RAW*>(&Type[0]) + 3*CACHELINE);

			nesting ::= 0;
			WHILE(type() != :EOF)
			{
				t ::= U4 type();
				isPunct ::= t < 64;
				next();
				isOpen ::= ((open_mask>>t) & isPunct);
				isClose ::= ((close_mask>>t) & isPunct);
				nesting += isOpen - isClose;

				IF(nesting > 0)
					CONTINUE;

				isDelim ::= ((delim_mask >> t) & isPunct);
				IF((nesting == 0) & isDelim)
					RETURN >t;

				IF(nesting < 0)
				{
					fail_pos(start, "Expected delimeter before nesting level ends");
					DIE;
				}
			}

			fail_pos(start,
				"Expected nesting to close before end of file");
			DIE;
		}

		[Punctuations...]
		skip_nesting_until_after(punct: Punctuations!...) tok::Type --
		{
			delim_mask: U4 := 0;
			(delim_mask |= <U4>(1) << <U1>(<tok::Type>(punct)))...;

			= skip_nesting_until_after_mask(delim_mask);
		}

		skip_nesting_until_mask(delim_mask: U4) tok::Type
		{
			open_mask  ::= tok::Type::FLAGS(:parentheseOpen,  :braceOpen,  :bracketOpen);
			close_mask ::= tok::Type::FLAGS(:parentheseClose, :braceClose, :bracketClose);

			IF((close_mask >> U4 type()) & (U4 type() < 64))
				fail("expected nesting to be opened here.");

			start ::= progress();

			PREFETCH_READ (<RAW*>(&Type[0]) + CACHELINE);
			PREFETCH_READ (<RAW*>(&Type[0]) + 2*CACHELINE);
			PREFETCH_READ (<RAW*>(&Type[0]) + 3*CACHELINE);

			nesting ::= 0;
			WHILE(type() != :EOF)
			{
				t ::= U4 type();
				isPunct ::= (t < 64);
				isOpen ::= (open_mask >> t) & isPunct;
				isClose ::= (close_mask >> t) & isPunct;
				isDelim ::= (delim_mask >> t) & isPunct;

				oldNesting ::= nesting;
				nesting += isOpen - isClose;

				IF((oldNesting == 0) & isDelim)
					RETURN >t;

				IF(nesting < 0)
					fail_pos(start, "Expected punctuation before nesting level ends");

				next();

			}

			fail_pos(
				start,
				"Expected nesting to close before end of file");
			DIE;
		}

		[Punctuations...]
		skip_nesting_until(punct: Punctuations!...) tok::Type --
		{
			delim_mask: U4 := 0;
			(delim_mask |= <U4>(1) << <U1>(<tok::Type>(punct)))...;
			
			= skip_nesting_until_mask(delim_mask);
		}

		skip_until_nesting_ends_or_mask(delim_mask: U4) tok::Type
		{
			open_mask: U4 := 0;
			open_mask |= <U4>(1) << <U1>(tok::Type::parentheseOpen);
			open_mask |= <U4>(1) << <U1>(tok::Type::braceOpen);
			open_mask |= <U4>(1) << <U1>(tok::Type::bracketOpen);

			close_mask: U4 := 0;
			close_mask |= <U4>(1) << <U1>(tok::Type::parentheseClose);
			close_mask |= <U4>(1) << <U1>(tok::Type::braceClose);
			close_mask |= <U4>(1) << <U1>(tok::Type::bracketClose);

			IF((close_mask >> U1 type()) & (U4 type() < 64))
				RETURN type();

			start ::= progress();

			PREFETCH_READ (<RAW*>(&Type[0]) + CACHELINE);
			PREFETCH_READ (<RAW*>(&Type[0]) + 2*CACHELINE);
			PREFETCH_READ (<RAW*>(&Type[0]) + 3*CACHELINE);

			nesting ::= 0;
			WHILE(type() != :EOF)
			{
				t ::= U4 type();
				isPunct ::= (t < 64);
				nest_diff ::= ((open_mask >> t) & isPunct) - ((close_mask >> t) & isPunct);
				nesting += nest_diff;

				IF(nesting > 1)
				{
					next();
					CONTINUE;
				}

				IF((nesting == 0) & ((delim_mask >> t) & isPunct))
					RETURN >t;

				IF(nesting < 0)
					RETURN >t;

				next();
			}

			fail_pos(start,
				"Expected nesting to close before end of file");
			DIE;
		}

		[Punctuations...]
		skip_until_nesting_ends_or(punct: Punctuations!...) tok::Type --
		{
			delim_mask: U4 := 0;
			(delim_mask |= tok::Type::FLAGS(punct))...;
			
			= skip_until_nesting_ends_or_mask(delim_mask);
		}

		[Punctuations...]
		skip_until_nesting_ends(punct: Punctuations!...) tok::Type --
		{
			= skip_until_nesting_ends_or_mask(0);
		}

		next_if(b: BOOL) VOID -- { Type += b; Token += b; }
		next() VOID --  { Type++;    Token++;    } 
		next2() VOID -- { Type += 2; Token += 2; }

		advance_by(amount: U4) VOID -- { Type += amount; Token += amount; }

		# type() tok::Type -- := *Type;
		# payload() tok::Payload -- := Payloads[Token];

		# context() CHAR #[#]
			:= Ctx
				?? std::str::c(Ctx->Name[])
				: "global scope"[#];

		Ctx: Trace *;

		# locals() ast::LocalPosition --
		{
			IF(!LocalCount)
				= 0;
			= LocalCount;
		}

		add_local() ast::LocalPosition
		{
			IF(!LocalCount)
				fail("registering local: Local tracking not configured");
			= ++LocalCount!;
		}

		[A...]
		fail(a: A!&&...) VOID --
		{
			fail_at(at(0).at(), <A!&&>(a)...);
		}
		[A...]
		fail_before(a: A!&&...) VOID --
		{
			fail_at(at(-1).at(), <A!&&>(a)...);
		}
		[A...]
		fail_pos(pos: U4, a: A!&&...) VOID --
		{
			fail_at(at_pos(pos).at(), <A!&&>(a)...);
		}

		[A...]
		fail_at(w: WHERE, a: A!&&...) VOID --
		{
			current ::= type();
			term::error(w,
				<A!&&>(a)..., " in ", context(),
				" at ", tok::name(current));
			DIE;
		}

		# at(offset: S1) src::Position --
			:= Positions[Token+offset].Pos;

		# at_pos(pos: U4) src::Position --
			:= Positions[pos].Pos;

		# here() src::Position -- := Positions[Token].Pos;

		LocalTracker
		{
			P: Parser *;
			{...};
			{&&mv}: P := mv.P { mv.P := NULL; }

			DESTRUCTOR
			{
				IF(P)
					P->LocalCount := NULL;
			}
		}
		/// This function starts tracking local variables 
		track_locals() LocalTracker
		{
			IF(!LocalCount)
			{
				LocalCount := :a(0);
				= &THIS;
			}
			= NULL;
		}

	PRIVATE:
		LocalCount: ast::LocalPosition -std::Opt;
		LocalNames: Identifier[#];
	}

	Trace
	{
		{
			p: Parser \,
			name: CHAR#[#]}:
			P(p),
			Name(name),
			Prev(p->Ctx)
		{
			P->Ctx := &THIS;
		}

		DESTRUCTOR
		{
			P->Ctx := Prev;
		}

		P: Parser\;
		Name: CHAR #[#];
		Prev: Trace *;
	}

	TokenSpan {
		File: src::File; Start: U4; End: U4;
		{...} --; {NULL} --; {} -- (NULL);

		# <BOOL> -- := Start != End;
		# ##THIS U4 -- := End - Start;
	}
}