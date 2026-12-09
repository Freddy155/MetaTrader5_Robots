# MT5 toolkit

Personal MetaTrader 5 scripts and Expert Advisors. Copy a file into the terminal `MQL5/Experts` folder and compile it in MetaEditor.

## Risky

`Risky.mq5` (version 1.53) does not open or close trades. It moves the stop loss on positions that are already open.

- The loss stays inside a cash budget. Percent mode freezes equity or balance when the EA starts, so a later drawdown does not pull the stop tighter. Fixed mode uses a money amount. A cost buffer is taken off that budget first.
- The budget is split equally across positions, or by position size. Split off gives each position the full budget.
- Trailing can follow by distance, by ATR, or by a chandelier stop. Break-even is optional.
- A stop is never moved to a wider loss. A minimum distance never widens a stop past the budget.
- After a partial close, the stop distance stays put. The original volume is remembered for that position.
- Settings are the EA inputs. Attach one copy per account. A second chart stands by and does not move stops.

Press R on the chart to run a pass immediately. That does not take a new snapshot of equity or balance. To snapshot again, change the risk mode, the risk amount, or equity versus balance, and press OK.

### Defaults that matter

| Input | Default | What it does |
| --- | --- | --- |
| Risk amount | 1.0 | 1% of the frozen base, or money in fixed mode |
| Percent of equity | on | Off uses balance |
| Tighten an existing stop | off | A position that already has a stop is left alone until you turn this on |
| Magic | 0 | Every expert on the matched symbols, including manual trades |
| Symbols | empty | This chart only. A comma list limits the symbols. `All symbols` ignores the chart |
| Trailing | on, ATR | Chart timeframe, period 14, multiple 2, start after 2 ATR |
| Cost buffer | 10% | Budget is divided by 1.10 |

A risk amount of 0, or a percent above 100, stops the EA. It will not trade with a substituted number.

Algo Trading must be on or no stop is moved.
