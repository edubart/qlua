# Validation benchmark set

Twelve programs written to look like ordinary Lua application code (game
scripting, configuration and text processing, business logic, small tools).
They are a held-out set: do not profile or tune against them. Run them only
at milestones, to see whether gains on the main suite carry over.

```sh
bench/run.sh --dir bench/validation --check           # verify outputs (~15 s)
bench/run.sh --dir bench/validation --label m-NAME    # time them
```

Same contract as the main suite: self-contained, optional size argument N,
default N runs about 0.3-0.35 s on stock Lua 5.5, one output line that is
byte-identical on Lua 5.5, LuaJIT and LuaJIT -joff, deterministic.

| program      | what it does                                                        |
|--------------|---------------------------------------------------------------------|
| config       | INI/TOML-like parser with patterns, schema validation, round trip   |
| exprparser   | recursive-descent calculator, AST evaluator, user functions, pcall  |
| gamelogic    | entity game tick, dispatch table per kind, grid collisions, churn   |
| inventory    | orders, group-by with string keys, sort with comparators, report    |
| matrixlib    | matrix/vector classes with metamethods, Gauss, inverse, power iter  |
| memoize      | vararg memoize, LRU (linked list + hash), skewed request workload   |
| observer     | event bus, closures, unsubscribe during dispatch, weak registries   |
| pathfinding  | A* and Dijkstra on a grid with a binary-heap open list              |
| queuesim     | coroutine processes, event loop, bounded queues, pcall + yield      |
| statemachine | table-driven TCP-like state machine over an event stream            |
| textwrap     | word wrap and justification, LCS line diff                          |
| tokenizer    | hand-written lexer with string.byte/sub/find, token statistics      |
