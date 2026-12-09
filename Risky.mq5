//+------------------------------------------------------------------+
//|                                    Risky.mq5                     |
//|                        Automatic Risk-Based Stop Loss Manager    |
//|                                                                  |
//|  Manages stop loss on positions that are already open:           |
//|  - Risk-based SL (% of a frozen equity/balance, or a fixed sum)  |
//|  - Equal split, or split by position size                        |
//|  - Auto trailing: distance, ATR, or chandelier, after a profit   |
//|    trigger. The first ATR trail sits near entry, then follows.   |
//|  - Optional break-even                                           |
//|  - Never loosens an existing stop                                 |
//|  - Partial closes keep the same stop distance (volume is saved)  |
//|  - Min distance never widens a stop past the risk budget         |
//|                                                                  |
//|  Settings are the EA inputs. Attach one copy per account.        |
//|  A second chart stands by.                                        |
//+------------------------------------------------------------------+
#property copyright   "Risky"
#property version     "1.53"
#property description "Risk-based stops with auto trailing. Never loosens a stop."

#include <Trade\Trade.mqh>

CTrade trade;

enum ENUM_RISK_MODE
{
   RISK_PERCENT = 0, // Percent
   RISK_FIXED   = 1  // Fixed amount
};

enum ENUM_SPLIT_MODE
{
   SPLIT_OFF     = 0, // Off
   SPLIT_EQUAL   = 1, // Equal
   SPLIT_BY_SIZE = 2  // By size
};

enum ENUM_DIST_UNIT
{
   DIST_POINTS = 0, // Points
   DIST_PIPS   = 1  // Pips
};

enum ENUM_TRAIL_MODE
{
   TRAIL_DISTANCE   = 0, // Distance
   TRAIL_ATR        = 1, // ATR from price
   TRAIL_CHANDELIER = 2  // Chandelier
};

input group "Risk"
input ENUM_RISK_MODE  InpRiskMode             = RISK_PERCENT; // Risk mode
input double          InpRiskValue            = 1.0;          // Risk amount (percent or money)
input bool            InpUseEquity            = true;         // Percent of equity (off = balance)
input bool            InpUseCurrentPrice      = false;        // Price from the market when no stop exists
input bool            InpUpdateExistingSL     = false;        // Tighten an existing stop
input bool            InpRecalcOnVolumeChange = true;         // Recalc after a partial close
input ENUM_SPLIT_MODE InpSplitMode            = SPLIT_EQUAL;  // Split the budget

input group "Distance"
input ENUM_DIST_UNIT  InpDistUnit             = DIST_POINTS;  // Distance unit

input group "Trailing"
input bool            InpEnableTrailing       = true;         // Trailing stop
input ENUM_TRAIL_MODE InpTrailMode            = TRAIL_ATR;    // Trail mode
input double          InpTrailingDistance     = 200;          // Distance
input double          InpTrailingStep         = 20;           // Distance step
input double          InpTrailActivateDist    = 200;          // Start after (distance)
input int             InpAtrPeriod            = 14;           // ATR period
input double          InpAtrMultiplier        = 2.0;          // ATR multiple
input double          InpAtrStep              = 0.25;         // ATR step
input double          InpTrailActivateAtr     = 2.0;          // Start after (ATR multiples)
input int             InpTrailLookback        = 14;           // Swing bars

input group "Break-even"
input bool            InpEnableBreakEven      = false;        // Break-even
input double          InpBreakEvenPoints      = 300;          // Break-even after
input double          InpBreakEvenOffset      = 0;            // Break-even offset

input group "Scope"
input ulong           InpMagicNumber          = 0;            // Magic (0 = every expert)
input string          InpSymbolFilter         = "";           // Symbols (comma list, empty = this chart)
input bool            InpAllSymbols           = false;        // Manage all symbols

input group "Safety"
input double          InpMinSLPoints          = 10;           // Minimum distance
input double          InpMaxSLPoints          = 10000;        // Maximum distance
input int             InpTimerInterval        = 3;            // Timer seconds
input double          InpCostBufferPercent    = 10.0;         // Cost buffer percent

input group "Advanced"
input bool            InpUsePreciseCalc       = true;         // Precise profit

struct SSettings
{
   ENUM_RISK_MODE  riskMode;
   double          riskValue;
   bool            useEquity;
   bool            useCurrentPrice;
   bool            updateExistingSL;
   bool            recalcOnVolumeChange;
   ENUM_SPLIT_MODE splitMode;
   ENUM_DIST_UNIT  distUnit;
   bool            enableTrailing;
   ENUM_TRAIL_MODE trailMode;
   double          trailingDistance;
   double          trailingStep;
   double          trailActivateDist;
   int             atrPeriod;
   double          atrMultiplier;
   double          atrStep;
   double          trailActivateAtr;
   int             trailLookback;
   bool            enableBreakEven;
   double          breakEvenPoints;
   double          breakEvenOffset;
   ulong           magicNumber;
   string          symbolFilter;
   bool            allSymbols;
   double          minSLPoints;
   double          maxSLPoints;
   int             timerInterval;
   double          costBufferPercent;
   bool            usePreciseCalc;
};

SSettings g;

struct PositionTrack
{
   ulong  ticket;
   double lastVolume;
   double initialVolume;
};
PositionTrack tracked[];
string        symbolsFilter[];

struct SAtrCache
{
   string symbol;
   int    period;
   int    handle;
};
SAtrCache g_atr[];

bool     g_needManage = false;
bool     g_manageBusy = false;
bool     g_lockOwner = false;
uint     g_seenOther = 0;
double   g_seenId = 0;
bool     g_tracksDirty = false;
uint     g_lastManageMs = 0;
double   g_frozenBase = 0;
long     g_login = 0;
string   g_warnSeen[];

void     CopyInputsToSettings(void);
void     ParseSymbolFilter(void);
void     SanitizeSettings(void);
void     ApplyTimer(void);
string   StateFileName(void);
string   TracksFileName(void);
string   LockName(void);
uint     LockToken(void);
void     RefreshLogin(void);
bool     SnapshotRiskBase(void);
bool     LoadRiskState(void);
bool     SaveRiskState(void);
bool     EnsureLock(void);
void     ReleaseLock(void);
bool     RulesHold(void);
void     TryManagePositions(void);
void     ManageAllPositions(void);
bool     PositionPassesFilters(void);
int      CountManagedPositions(void);
double   SumManagedWeights(void);
double   PositionMoneyWeight(const string symbol, const double volume);
double   VolumeScale(const ulong ticket, const double volume);
double   PositionRiskMoney(const double totalRisk, const int managed,
                           const double weight, const double weightSum, const double scale);
double   CalculateRiskMoney(void);
double   CalculateSLDistance(const string symbol, const double volume, const double refPrice,
                             const ENUM_POSITION_TYPE posType, const double riskMoney);
double   SnapToTick(const double price, const double tickSize);
double   PipSize(const string symbol);
double   UnitToPrice(const string symbol, const double amount);
double   ClampToLegalStop(const string symbol, const ENUM_POSITION_TYPE posType, const double sl,
                          const double bid, const double ask, const double minGap, const double tickSize);
bool     IsStopLegal(const ENUM_POSITION_TYPE posType, const double sl,
                     const double bid, const double ask, const double minGap);
bool     IsTighterSL(const ENUM_POSITION_TYPE posType, const double newSL,
                     const double currentSL, const double tickSize);
void     ConsiderCandidate(const ENUM_POSITION_TYPE posType, const double proposed,
                           const double currentSL, const double tickSize,
                           const double bid, const double ask, const double minGap,
                           const string why, double &best, string &reason, bool &any);
bool     StepAllows(const ENUM_POSITION_TYPE posType, const double proposed,
                    const double currentSL, const double stepPrice, const double tickSize);
bool     TradingContextOk(const string symbol);
bool     ModifyPositionSL(const ulong ticket, const double newSL, const double tp,
                          const string reason, const string symbol);
double   GetLastVolume(const ulong ticket);
double   GetInitialVolume(const ulong ticket);
void     UpdateLastVolume(const ulong ticket, const double volume);
void     CleanTrackedPositions(void);
double   RecoverInitialVolume(const ulong ticket);
bool     SaveTracks(void);
bool     LoadTracks(void);
void     WarnOnce(const string key, const string message);
void     ReleaseAtrCache(void);
int      AtrHandle(const string symbol);
double   AtrValue(const string symbol);
bool     TrailActivated(const string symbol, const double profitDist);
bool     TrailStopPrice(const string symbol, const ENUM_POSITION_TYPE posType,
                        const double bid, const double ask, double &price);
double   TrailStepPrice(const string symbol);
string   TrailModeName(void);
string   TrailReason(void);
string   ReadTrimmedLine(const string text);
void     ClearOldChartUi(void);

//+------------------------------------------------------------------+
void ClearOldChartUi(void)
{
   ObjectDelete(0, "ARSL_BtnOpenPanel");
   ObjectDelete(0, "ARSL_ModalOverlay");
   ObjectDelete(0, "ARSL_Status");
   ObjectDelete(0, "ARSL_StatusBg");
   for(int i = ObjectsTotal(0, 0, -1) - 1; i >= 0; i--)
   {
      string name = ObjectName(0, i, 0, -1);
      if(StringFind(name, "RiskyPanel") == 0)
         ObjectDelete(0, name);
   }
}

//+------------------------------------------------------------------+
bool RulesHold(void)
{
   if(!IsTighterSL(POSITION_TYPE_BUY, 10, 0, 0.01))
      return false;
   if(!IsTighterSL(POSITION_TYPE_BUY, 10, 9, 0.01))
      return false;
   if(IsTighterSL(POSITION_TYPE_BUY, 9, 10, 0.01))
      return false;
   if(!IsTighterSL(POSITION_TYPE_SELL, 9, 10, 0.01))
      return false;
   if(IsTighterSL(POSITION_TYPE_SELL, 10, 9, 0.01))
      return false;

   ENUM_SPLIT_MODE prev = g.splitMode;
   g.splitMode = SPLIT_EQUAL;
   bool ok = (MathAbs(PositionRiskMoney(10, 2, 1, 4, 0.5) - 2.5) < 1e-9);
   g.splitMode = SPLIT_BY_SIZE;
   ok = ok && (MathAbs(PositionRiskMoney(10, 2, 1, 4, 0.5) - 2.5) < 1e-9);
   g.splitMode = SPLIT_OFF;
   ok = ok && (MathAbs(PositionRiskMoney(10, 2, 1, 4, 0.5) - 5.0) < 1e-9);
   g.splitMode = prev;
   return ok;
}

//+------------------------------------------------------------------+
int OnInit()
{
   ClearOldChartUi();
   RefreshLogin();
   CopyInputsToSettings();
   SanitizeSettings();
   if(g.riskValue <= 0.0 || (g.riskMode == RISK_PERCENT && g.riskValue > 100.0))
   {
      Print("Risk amount must be above 0, and percent risk cannot exceed 100. Stops were not managed.");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(!RulesHold())
   {
      Print("Risky self-check failed. Stops were not managed.");
      return INIT_FAILED;
   }

   ParseSymbolFilter();
   if(g.allSymbols && ArraySize(symbolsFilter) > 0)
      WarnOnce("filter", "Symbol filter is set, so only those symbols are managed.");

   bool stateLoaded = LoadRiskState();
   LoadTracks();

   trade.SetDeviationInPoints(20);
   trade.LogLevel(LOG_LEVEL_ERRORS);
   ApplyTimer();

   if(g.magicNumber == 0)
      Print("Magic is 0: every expert on the matched symbols is managed. Set a magic to limit that.");

   if(EnsureLock())
   {
      if(!stateLoaded || g_frozenBase <= 0)
         SnapshotRiskBase();
      PrintFormat("Risky 1.53 on %s | trail %s | frozen base %.2f | budget %.2f",
                  _Symbol, TrailModeName(), g_frozenBase, CalculateRiskMoney());
      g_needManage = true;
      TryManagePositions();
   }
   else
      Print("Risky 1.53 is standing by. Another chart is already managing this account.");

   ChartRedraw();
   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   EventKillTimer();
   ReleaseLock();
   ReleaseAtrCache();
   if(g_tracksDirty)
      SaveTracks();
   ClearOldChartUi();
   ChartRedraw();
}

//+------------------------------------------------------------------+
void OnTimer()
{
   TryManagePositions();
}

//+------------------------------------------------------------------+
void OnTick()
{
   if(g.enableTrailing || g.enableBreakEven || g_needManage)
      TryManagePositions();
}

//+------------------------------------------------------------------+
void OnTradeTransaction(const MqlTradeTransaction &trans,
                        const MqlTradeRequest &request,
                        const MqlTradeResult &result)
{
   if(trans.type == TRADE_TRANSACTION_DEAL_ADD ||
      trans.type == TRADE_TRANSACTION_POSITION)
      g_needManage = true;
}

//+------------------------------------------------------------------+
void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam)
{
   if(id != CHARTEVENT_KEYDOWN || lparam != 'R')
      return;
   Print("Manual refresh. The frozen risk base stays as it is.");
   g_needManage = true;
   TryManagePositions();
}

//+------------------------------------------------------------------+
void WarnOnce(const string key, const string message)
{
   for(int i = 0; i < ArraySize(g_warnSeen); i++)
   {
      if(g_warnSeen[i] == key)
         return;
   }
   int n = ArraySize(g_warnSeen);
   ArrayResize(g_warnSeen, n + 1);
   g_warnSeen[n] = key;
   Print(message);
}

//+------------------------------------------------------------------+
void RefreshLogin(void)
{
   long id = AccountInfoInteger(ACCOUNT_LOGIN);
   if(id > 0)
      g_login = id;
}

//+------------------------------------------------------------------+
string StateFileName(void)
{
   RefreshLogin();
   return "Risky_" + IntegerToString(g_login) + "_state.txt";
}

//+------------------------------------------------------------------+
string TracksFileName(void)
{
   RefreshLogin();
   return "Risky_" + IntegerToString(g_login) + "_tracks.csv";
}

//+------------------------------------------------------------------+
string LockName(void)
{
   RefreshLogin();
   return "RiskyLock" + IntegerToString(g_login);
}

//+------------------------------------------------------------------+
uint LockToken(void)
{
   // shortcut: folded 32-bit chart ids can collide, switch to a string lock if two charts both manage
   ulong id = (ulong)ChartID();
   uint token = (uint)id ^ (uint)(id >> 32);
   if(token == 0)
      token = 1;
   return token;
}

//+------------------------------------------------------------------+
string ReadTrimmedLine(const string text)
{
   string line = text;
   StringReplace(line, "\r", "");
   StringTrimLeft(line);
   StringTrimRight(line);
   return line;
}

//+------------------------------------------------------------------+
bool EnsureLock(void)
{
   string lock = LockName();
   string beat = lock + "T";
   double mine = (double)LockToken();
   uint now = GetTickCount();
   uint staleMs = 60000;
   if(g.timerInterval > 15)
      staleMs = (uint)g.timerInterval * 4000;

   if(!GlobalVariableCheck(lock))
      GlobalVariableSet(lock, 0);
   double cur = GlobalVariableGet(lock);
   if(cur == mine)
   {
      GlobalVariableSet(beat, (double)now);
      g_lockOwner = true;
      g_seenId = 0;
      return true;
   }

   bool stale = false;
   if(cur != 0)
   {
      if(GlobalVariableCheck(beat))
         stale = (now - (uint)GlobalVariableGet(beat) > staleMs);
      else if(g_seenId == cur)
         stale = (now - g_seenOther > staleMs);
      else
      {
         g_seenId = cur;
         g_seenOther = now;
      }
   }

   if(cur != 0 && !stale)
   {
      g_lockOwner = false;
      WarnOnce("locked", "Another Risky chart is already managing this account. This copy will not move stops.");
      return false;
   }

   if(!GlobalVariableSetOnCondition(lock, mine, cur))
   {
      g_lockOwner = false;
      WarnOnce("locked", "Another Risky chart is already managing this account. This copy will not move stops.");
      return false;
   }
   GlobalVariableSet(beat, (double)now);
   if(GlobalVariableGet(lock) != mine)
   {
      g_lockOwner = false;
      return false;
   }
   g_lockOwner = true;
   g_seenId = 0;
   if(stale)
      WarnOnce("locktake", "The other Risky copy went quiet. This chart is managing stops now.");
   return true;
}

//+------------------------------------------------------------------+
void ReleaseLock(void)
{
   string lock = LockName();
   if(GlobalVariableCheck(lock) && GlobalVariableGet(lock) == (double)LockToken())
   {
      GlobalVariableDel(lock);
      GlobalVariableDel(lock + "T");
   }
   g_lockOwner = false;
   g_seenId = 0;
}

//+------------------------------------------------------------------+
bool SnapshotRiskBase(void)
{
   RefreshLogin();
   double base = g.useEquity ? AccountInfoDouble(ACCOUNT_EQUITY)
                             : AccountInfoDouble(ACCOUNT_BALANCE);
   if(base <= 0)
      base = AccountInfoDouble(ACCOUNT_BALANCE);
   if(base <= 0)
      base = AccountInfoDouble(ACCOUNT_EQUITY);
   if(base <= 0)
      return false;
   g_frozenBase = base;
   if(g_lockOwner)
      SaveRiskState();
   return true;
}

//+------------------------------------------------------------------+
bool SaveRiskState(void)
{
   int h = FileOpen(StateFileName(), FILE_WRITE | FILE_TXT | FILE_ANSI);
   if(h == INVALID_HANDLE)
   {
      WarnOnce("savestate", "Could not save the frozen risk base.");
      return false;
   }
   FileWriteString(h, "login=" + IntegerToString(g_login) + "\n");
   FileWriteString(h, "riskMode=" + IntegerToString((int)g.riskMode) + "\n");
   FileWriteString(h, "riskValue=" + DoubleToString(g.riskValue, 8) + "\n");
   FileWriteString(h, "useEquity=" + IntegerToString((int)g.useEquity) + "\n");
   FileWriteString(h, "frozenBase=" + DoubleToString(g_frozenBase, 8) + "\n");
   FileClose(h);
   return true;
}

//+------------------------------------------------------------------+
bool LoadRiskState(void)
{
   string name = StateFileName();
   if(!FileIsExist(name))
      return false;
   int h = FileOpen(name, FILE_READ | FILE_TXT | FILE_ANSI);
   if(h == INVALID_HANDLE)
      return false;

   long   login = -1;
   int    mode = -1;
   double value = -1;
   int    equity = -1;
   double base = 0;
   bool   sawBase = false;

   while(!FileIsEnding(h))
   {
      string line = ReadTrimmedLine(FileReadString(h));
      if(StringLen(line) == 0 || StringSubstr(line, 0, 1) == "#")
         continue;
      int eq = StringFind(line, "=");
      if(eq <= 0)
         continue;
      string key = StringSubstr(line, 0, eq);
      string val = StringSubstr(line, eq + 1);
      if(key == "login") login = (long)StringToInteger(val);
      else if(key == "riskMode") mode = (int)StringToInteger(val);
      else if(key == "riskValue") value = StringToDouble(val);
      else if(key == "useEquity") equity = (int)StringToInteger(val);
      else if(key == "frozenBase")
      {
         base = StringToDouble(val);
         sawBase = true;
      }
   }
   FileClose(h);

   if(!sawBase || base <= 0)
      return false;
   if(login != g_login)
      return false;
   if(mode != (int)g.riskMode)
      return false;
   if(MathAbs(value - g.riskValue) > 1e-6)
      return false;
   if((equity != 0) != g.useEquity)
      return false;

   g_frozenBase = base;
   PrintFormat("Frozen risk base kept at %.2f (drawdown will not pull stops in).", g_frozenBase);
   return true;
}

//+------------------------------------------------------------------+
bool LoadTracks(void)
{
   ArrayResize(tracked, 0);
   string name = TracksFileName();
   if(!FileIsExist(name))
      return false;
   int h = FileOpen(name, FILE_READ | FILE_TXT | FILE_ANSI);
   if(h == INVALID_HANDLE)
      return false;

   while(!FileIsEnding(h))
   {
      string line = ReadTrimmedLine(FileReadString(h));
      if(StringLen(line) == 0 || StringSubstr(line, 0, 1) == "#")
         continue;
      string parts[];
      if(StringSplit(line, ',', parts) < 3)
         continue;
      ulong ticket = (ulong)StringToInteger(parts[0]);
      double initial = StringToDouble(parts[1]);
      double last = StringToDouble(parts[2]);
      if(ticket == 0 || initial <= 0)
         continue;
      int n = ArraySize(tracked);
      ArrayResize(tracked, n + 1);
      tracked[n].ticket = ticket;
      tracked[n].initialVolume = initial;
      tracked[n].lastVolume = (last > 0 ? last : initial);
   }
   FileClose(h);
   g_tracksDirty = false;
   return true;
}

//+------------------------------------------------------------------+
bool SaveTracks(void)
{
   int h = FileOpen(TracksFileName(), FILE_WRITE | FILE_TXT | FILE_ANSI);
   if(h == INVALID_HANDLE)
   {
      WarnOnce("savetracks", "Could not save position volume memory.");
      return false;
   }
   FileWriteString(h, "# ticket,initialVolume,lastVolume\n");
   for(int i = 0; i < ArraySize(tracked); i++)
   {
      FileWriteString(h, StringFormat("%I64u,%s,%s\n",
                      tracked[i].ticket,
                      DoubleToString(tracked[i].initialVolume, 8),
                      DoubleToString(tracked[i].lastVolume, 8)));
   }
   FileClose(h);
   g_tracksDirty = false;
   return true;
}

//+------------------------------------------------------------------+
void TryManagePositions(void)
{
   if(g_manageBusy)
      return;
   if(!EnsureLock())
   {
      return;
   }
   if(g.riskMode == RISK_PERCENT && g_frozenBase <= 0)
   {
      if(!LoadRiskState())
         SnapshotRiskBase();
   }

   uint now = GetTickCount();
   uint minInterval = (g.enableTrailing || g.enableBreakEven) ? 300 : 800;
   if(!g_needManage && (now - g_lastManageMs) < minInterval)
      return;

   g_manageBusy = true;
   ManageAllPositions();
   g_manageBusy = false;
   g_needManage = false;
   g_lastManageMs = now;
}

//+------------------------------------------------------------------+
void ManageAllPositions(void)
{
   CleanTrackedPositions();
   int managed = CountManagedPositions();
   double totalRisk = CalculateRiskMoney();

   if(managed <= 0)
   {
      if(g_tracksDirty)
         SaveTracks();
      return;
   }
   if(totalRisk <= 0)
   {
      WarnOnce("nobudget", "Risk budget is zero. Stops were left unchanged.");
      if(g_tracksDirty)
         SaveTracks();
      return;
   }

   if(g.splitMode == SPLIT_OFF && managed > 1)
      WarnOnce("nosplit", StringFormat("Split is off: each of %d positions can lose %.2f (combined %.2f).",
               managed, totalRisk, totalRisk * managed));

   double weightSum = 0;
   if(g.splitMode == SPLIT_BY_SIZE)
   {
      weightSum = SumManagedWeights();
      if(weightSum <= 0)
         WarnOnce("noweight", "Position size weights were unavailable. This pass uses an equal split.");
   }

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;
      if(!PositionPassesFilters())
         continue;

      string symbol = PositionGetString(POSITION_SYMBOL);
      if(!TradingContextOk(symbol))
         continue;

      double currentSL = PositionGetDouble(POSITION_SL);
      double currentTP = PositionGetDouble(POSITION_TP);
      double volume    = PositionGetDouble(POSITION_VOLUME);
      double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
      ENUM_POSITION_TYPE posType = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      double point     = SymbolInfoDouble(symbol, SYMBOL_POINT);
      double tickSize  = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_SIZE);
      double bid       = SymbolInfoDouble(symbol, SYMBOL_BID);
      double ask       = SymbolInfoDouble(symbol, SYMBOL_ASK);
      int    stopsPts  = (int)SymbolInfoInteger(symbol, SYMBOL_TRADE_STOPS_LEVEL);
      int    freezePts = (int)SymbolInfoInteger(symbol, SYMBOL_TRADE_FREEZE_LEVEL);

      if(point <= 0 || tickSize <= 0 || bid <= 0 || ask <= 0 || volume <= 0)
      {
         WarnOnce("quote" + symbol, StringFormat("Skip %s: invalid quote or volume.", symbol));
         continue;
      }

      double minGap = MathMax((double)stopsPts, (double)freezePts) * point;
      if(minGap < tickSize)
         minGap = tickSize;

      double prevVolume = GetLastVolume(ticket);
      bool volumeChanged = (prevVolume > 0.0 && MathAbs(volume - prevVolume) > 0.00000001);
      UpdateLastVolume(ticket, volume);
      double scale = VolumeScale(ticket, volume);
      double weight = PositionMoneyWeight(symbol, volume);
      double profitDist = (posType == POSITION_TYPE_BUY) ? (bid - openPrice) : (openPrice - ask);

      bool needRisk = (currentSL == 0.0 || g.updateExistingSL ||
                       (g.recalcOnVolumeChange && volumeChanged));

      double best = currentSL;
      string why = "";
      bool any = false;

      if(needRisk)
      {
         double posRisk = PositionRiskMoney(totalRisk, managed, weight, weightSum, scale);
         double refPrice = openPrice;
         if(g.useCurrentPrice && currentSL == 0.0)
            refPrice = (posType == POSITION_TYPE_BUY) ? bid : ask;

         double slDistance = CalculateSLDistance(symbol, volume, refPrice, posType, posRisk);
         if(slDistance <= 0.0)
         {
            WarnOnce("nodist" + IntegerToString((long)ticket),
                     StringFormat("No risk distance for ticket %I64u (%s).", ticket, symbol));
         }
         else
         {
            double maxDist = UnitToPrice(symbol, g.maxSLPoints);
            double minDist = UnitToPrice(symbol, g.minSLPoints);
            if(maxDist > 0.0 && slDistance > maxDist)
            {
               WarnOnce("max" + symbol,
                        StringFormat("%s: max distance capped the stop, so the loss is under the risk budget.", symbol));
               slDistance = maxDist;
            }
            if(minDist > 0.0 && slDistance + tickSize < minDist)
               WarnOnce("min" + symbol,
                        StringFormat("%s: risk stop is tighter than Min distance. Min was not applied, because that would exceed the risk budget.", symbol));

            double rawSL = (posType == POSITION_TYPE_BUY) ? (refPrice - slDistance)
                                                          : (refPrice + slDistance);
            double legal = ClampToLegalStop(symbol, posType, rawSL, bid, ask, minGap, tickSize);
            if(legal > 0.0)
            {
               double widen = (posType == POSITION_TYPE_BUY) ? (rawSL - legal) : (legal - rawSL);
               if(widen > tickSize)
                  WarnOnce("broker" + symbol,
                           StringFormat("%s: the broker stop level forced a wider stop than the risk budget. This is the tightest stop it will accept.", symbol));
               string reason = (volumeChanged ? "Risk (volume)" : "Risk");
               ConsiderCandidate(posType, legal, currentSL, tickSize, bid, ask, minGap,
                                 reason, best, why, any);
            }
         }
      }

      if(g.enableBreakEven)
      {
         double beNeed = UnitToPrice(symbol, g.breakEvenPoints);
         if(profitDist + (tickSize * 0.01) >= beNeed)
         {
            double offset = UnitToPrice(symbol, g.breakEvenOffset);
            double beRaw = openPrice;
            if(offset > 0.0)
               beRaw = (posType == POSITION_TYPE_BUY) ? (openPrice + offset) : (openPrice - offset);
            double beLegal = ClampToLegalStop(symbol, posType, beRaw, bid, ask, minGap, tickSize);
            bool kept = false;
            if(beLegal > 0.0)
            {
               if(posType == POSITION_TYPE_BUY)
                  kept = (beLegal >= beRaw - tickSize * 0.5);
               else
                  kept = (beLegal <= beRaw + tickSize * 0.5);
            }
            if(kept)
               ConsiderCandidate(posType, beLegal, currentSL, tickSize, bid, ask, minGap,
                                 "BreakEven", best, why, any);
         }
      }

      if(g.enableTrailing && TrailActivated(symbol, profitDist))
      {
         double trailRaw = 0;
         if(TrailStopPrice(symbol, posType, bid, ask, trailRaw))
         {
            double trailLegal = ClampToLegalStop(symbol, posType, trailRaw, bid, ask, minGap, tickSize);
            if(trailLegal > 0.0 && StepAllows(posType, trailLegal, currentSL, TrailStepPrice(symbol), tickSize))
               ConsiderCandidate(posType, trailLegal, currentSL, tickSize, bid, ask, minGap,
                                 TrailReason(), best, why, any);
         }
      }

      if(any && MathAbs(best - currentSL) >= tickSize * 0.5)
         ModifyPositionSL(ticket, best, currentTP, why, symbol);
   }

   if(g_tracksDirty)
      SaveTracks();
}

//+------------------------------------------------------------------+
bool PositionPassesFilters(void)
{
   if(g.magicNumber != 0 && PositionGetInteger(POSITION_MAGIC) != (long)g.magicNumber)
      return false;

   string symbol = PositionGetString(POSITION_SYMBOL);
   if(ArraySize(symbolsFilter) > 0)
   {
      string have = symbol;
      StringToUpper(have);
      for(int s = 0; s < ArraySize(symbolsFilter); s++)
      {
         if(have == symbolsFilter[s])
            return true;
      }
      return false;
   }
   if(!g.allSymbols)
      return (symbol == _Symbol);
   return true;
}

//+------------------------------------------------------------------+
int CountManagedPositions(void)
{
   int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;
      if(PositionPassesFilters())
         n++;
   }
   return n;
}

//+------------------------------------------------------------------+
double PositionMoneyWeight(const string symbol, const double volume)
{
   double tickSize = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_SIZE);
   double tickValue = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_VALUE);
   if(tickSize <= 0 || tickValue <= 0 || volume <= 0)
      return 0;
   return volume * tickValue / tickSize;
}

//+------------------------------------------------------------------+
double SumManagedWeights(void)
{
   double sum = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;
      if(!PositionPassesFilters())
         continue;
      sum += PositionMoneyWeight(PositionGetString(POSITION_SYMBOL),
                                 PositionGetDouble(POSITION_VOLUME));
   }
   return sum;
}

//+------------------------------------------------------------------+
double VolumeScale(const ulong ticket, const double volume)
{
   double initial = GetInitialVolume(ticket);
   if(initial <= 0 || volume <= 0)
      return 1;
   double scale = volume / initial;
   if(scale < 0)
      return 0;
   if(scale > 1)
      return 1;
   return scale;
}

//+------------------------------------------------------------------+
double PositionRiskMoney(const double totalRisk, const int managed,
                         const double weight, const double weightSum, const double scale)
{
   if(managed <= 0 || totalRisk <= 0)
      return 0;
   if(g.splitMode == SPLIT_OFF)
      return totalRisk * scale;
   if(g.splitMode == SPLIT_BY_SIZE && weightSum > 0 && weight > 0)
      return totalRisk * (weight / weightSum);
   return (totalRisk / (double)managed) * scale;
}

//+------------------------------------------------------------------+
double CalculateRiskMoney(void)
{
   double raw = 0;
   if(g.riskMode == RISK_FIXED)
      raw = g.riskValue;
   else
   {
      double base = g_frozenBase;
      if(base <= 0)
      {
         base = g.useEquity ? AccountInfoDouble(ACCOUNT_EQUITY)
                            : AccountInfoDouble(ACCOUNT_BALANCE);
      }
      raw = base * g.riskValue / 100.0;
   }
   double pad = 1.0 + g.costBufferPercent / 100.0;
   if(pad < 1.0)
      pad = 1.0;
   return raw / pad;
}

//+------------------------------------------------------------------+
double CalculateSLDistance(const string symbol, const double volume, const double refPrice,
                           const ENUM_POSITION_TYPE posType, const double riskMoney)
{
   if(volume <= 0 || riskMoney <= 0 || refPrice <= 0)
      return 0;

   double tickSize  = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_SIZE);
   double tickValue = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_VALUE);
   if(tickSize <= 0 || tickValue <= 0)
      return 0;

   double moneyPerPriceUnit = (tickValue / tickSize) * volume;
   if(moneyPerPriceUnit <= 0)
      return 0;

   double approxDistance = riskMoney / moneyPerPriceUnit;
   if(!g.usePreciseCalc)
      return approxDistance;

   double low  = 0;
   double high = MathMax(approxDistance * 3.0, refPrice * 0.5);
   double best = approxDistance;
   ENUM_ORDER_TYPE orderType = (posType == POSITION_TYPE_BUY) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;

   for(int iter = 0; iter < 25; iter++)
   {
      double mid = (low + high) / 2.0;
      double testSL = (posType == POSITION_TYPE_BUY) ? (refPrice - mid) : (refPrice + mid);
      if(testSL <= 0)
      {
         high = mid;
         continue;
      }
      double profit = 0;
      if(!OrderCalcProfit(orderType, symbol, volume, refPrice, testSL, profit))
         return best;

      double loss = -profit;
      if(MathAbs(loss - riskMoney) < riskMoney * 0.01)
         return mid;

      if(loss < riskMoney)
         low = mid;
      else
         high = mid;
      best = mid;
   }
   return best;
}

//+------------------------------------------------------------------+
double SnapToTick(const double price, const double tickSize)
{
   if(tickSize <= 0)
      return price;
   return MathRound(price / tickSize) * tickSize;
}

//+------------------------------------------------------------------+
double PipSize(const string symbol)
{
   double point = SymbolInfoDouble(symbol, SYMBOL_POINT);
   int digits = (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS);
   if(digits == 3 || digits == 5)
      return point * 10.0;
   return point;
}

//+------------------------------------------------------------------+
double UnitToPrice(const string symbol, const double amount)
{
   if(amount <= 0)
      return 0;
   if(g.distUnit == DIST_PIPS)
      return amount * PipSize(symbol);
   return amount * SymbolInfoDouble(symbol, SYMBOL_POINT);
}

//+------------------------------------------------------------------+
double ClampToLegalStop(const string symbol, const ENUM_POSITION_TYPE posType, const double sl,
                        const double bid, const double ask, const double minGap, const double tickSize)
{
   if(tickSize <= 0 || sl <= 0)
      return 0;
   int digits = (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS);
   double s = NormalizeDouble(MathRound(sl / tickSize) * tickSize, digits);
   if(posType == POSITION_TYPE_BUY)
   {
      double limit = bid - minGap;
      if(s > limit)
         s = NormalizeDouble(MathFloor(limit / tickSize) * tickSize, digits);
      if(s > limit)
         s = NormalizeDouble(s - tickSize, digits);
   }
   else
   {
      double limit = ask + minGap;
      if(s < limit)
         s = NormalizeDouble(MathCeil(limit / tickSize) * tickSize, digits);
      if(s < limit)
         s = NormalizeDouble(s + tickSize, digits);
   }
   if(s <= 0)
      return 0;
   if(!IsStopLegal(posType, s, bid, ask, minGap))
      return 0;
   return s;
}

//+------------------------------------------------------------------+
bool IsStopLegal(const ENUM_POSITION_TYPE posType, const double sl,
                 const double bid, const double ask, const double minGap)
{
   if(sl <= 0)
      return false;
   if(posType == POSITION_TYPE_BUY)
      return (sl <= bid - minGap);
   return (sl >= ask + minGap);
}

//+------------------------------------------------------------------+
bool IsTighterSL(const ENUM_POSITION_TYPE posType, const double newSL,
                 const double currentSL, const double tickSize)
{
   if(currentSL == 0)
      return true;
   double eps = tickSize * 0.5;
   if(posType == POSITION_TYPE_BUY)
      return (newSL > currentSL + eps);
   return (newSL < currentSL - eps);
}

//+------------------------------------------------------------------+
void ConsiderCandidate(const ENUM_POSITION_TYPE posType, const double proposed,
                       const double currentSL, const double tickSize,
                       const double bid, const double ask, const double minGap,
                       const string why, double &best, string &reason, bool &any)
{
   if(proposed <= 0)
      return;
   if(!IsStopLegal(posType, proposed, bid, ask, minGap))
      return;
   if(!IsTighterSL(posType, proposed, currentSL, tickSize))
      return;
   if(!any || IsTighterSL(posType, proposed, best, tickSize))
   {
      best = proposed;
      reason = why;
      any = true;
   }
}

//+------------------------------------------------------------------+
bool StepAllows(const ENUM_POSITION_TYPE posType, const double proposed,
                const double currentSL, const double stepPrice, const double tickSize)
{
   if(stepPrice <= 0 || currentSL <= 0)
      return true;
   double improvement = (posType == POSITION_TYPE_BUY) ? (proposed - currentSL) : (currentSL - proposed);
   return (improvement + tickSize * 0.01 >= stepPrice);
}

//+------------------------------------------------------------------+
bool ModifyPositionSL(const ulong ticket, const double newSL, const double tp,
                      const string reason, const string symbol)
{
   int digits = (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS);
   double sl = NormalizeDouble(newSL, digits);
   ResetLastError();
   if(!trade.PositionModify(ticket, sl, tp))
   {
      WarnOnce(StringFormat("modfail%I64u_%u", ticket, trade.ResultRetcode()),
               StringFormat("Failed to modify SL (%s) ticket %I64u  retcode=%u  %s  lastError=%d",
                            reason, ticket, trade.ResultRetcode(),
                            trade.ResultRetcodeDescription(), GetLastError()));
      return false;
   }
   PrintFormat("%s SL updated | %s | Ticket: %I64u | SL: %s",
               reason, symbol, ticket, DoubleToString(sl, digits));
   return true;
}

//+------------------------------------------------------------------+
bool TradingContextOk(const string symbol)
{
   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) || !MQLInfoInteger(MQL_TRADE_ALLOWED))
   {
      WarnOnce("tradeoff", "Algo Trading is off. Stops were not moved.");
      return false;
   }
   long mode = SymbolInfoInteger(symbol, SYMBOL_TRADE_MODE);
   if(mode == SYMBOL_TRADE_MODE_DISABLED)
      return false;
   return true;
}

//+------------------------------------------------------------------+
double GetLastVolume(const ulong ticket)
{
   for(int i = 0; i < ArraySize(tracked); i++)
   {
      if(tracked[i].ticket == ticket)
         return tracked[i].lastVolume;
   }
   return 0;
}

//+------------------------------------------------------------------+
double GetInitialVolume(const ulong ticket)
{
   for(int i = 0; i < ArraySize(tracked); i++)
   {
      if(tracked[i].ticket == ticket)
         return tracked[i].initialVolume;
   }
   return 0;
}

//+------------------------------------------------------------------+
void UpdateLastVolume(const ulong ticket, const double volume)
{
   for(int i = 0; i < ArraySize(tracked); i++)
   {
      if(tracked[i].ticket != ticket)
         continue;
      if(volume > tracked[i].initialVolume + 0.00000001)
      {
         tracked[i].initialVolume = volume;
         g_tracksDirty = true;
      }
      if(MathAbs(tracked[i].lastVolume - volume) > 0.00000001)
      {
         tracked[i].lastVolume = volume;
         g_tracksDirty = true;
      }
      return;
   }

   double initial = RecoverInitialVolume(ticket);
   if(initial < volume)
      initial = volume;
   int size = ArraySize(tracked);
   ArrayResize(tracked, size + 1);
   tracked[size].ticket = ticket;
   tracked[size].lastVolume = volume;
   tracked[size].initialVolume = initial;
   g_tracksDirty = true;
}

//+------------------------------------------------------------------+
double RecoverInitialVolume(const ulong ticket)
{
   if(!PositionSelectByTicket(ticket))
      return 0;
   double current = PositionGetDouble(POSITION_VOLUME);
   ulong ident = (ulong)PositionGetInteger(POSITION_IDENTIFIER);
   if(ident == 0 || !HistorySelectByPosition(ident))
   {
      PositionSelectByTicket(ticket);
      return current;
   }

   int n = HistoryDealsTotal();
   if(n <= 0)
   {
      PositionSelectByTicket(ticket);
      return current;
   }

   ulong deals[];
   ArrayResize(deals, n);
   int m = 0;
   for(int i = 0; i < n; i++)
   {
      ulong deal = HistoryDealGetTicket(i);
      if(deal == 0)
         continue;
      deals[m] = deal;
      m++;
   }

   for(int a = 0; a < m; a++)
   {
      for(int b = a + 1; b < m; b++)
      {
         datetime ta = (datetime)HistoryDealGetInteger(deals[a], DEAL_TIME);
         datetime tb = (datetime)HistoryDealGetInteger(deals[b], DEAL_TIME);
         if(tb < ta || (tb == ta && deals[b] < deals[a]))
         {
            ulong tmp = deals[a];
            deals[a] = deals[b];
            deals[b] = tmp;
         }
      }
   }

   double running = 0;
   double peak = 0;
   for(int k = 0; k < m; k++)
   {
      long entry = HistoryDealGetInteger(deals[k], DEAL_ENTRY);
      double vol = HistoryDealGetDouble(deals[k], DEAL_VOLUME);
      if(entry == DEAL_ENTRY_IN)
         running += vol;
      else if(entry == DEAL_ENTRY_OUT || entry == DEAL_ENTRY_OUT_BY)
         running -= vol;
      else if(entry == DEAL_ENTRY_INOUT)
         running = vol;
      if(running > peak)
         peak = running;
   }

   PositionSelectByTicket(ticket);
   if(peak < current)
      peak = current;
   return peak;
}

//+------------------------------------------------------------------+
void CleanTrackedPositions(void)
{
   for(int i = ArraySize(tracked) - 1; i >= 0; i--)
   {
      if(PositionSelectByTicket(tracked[i].ticket))
         continue;
      int last = ArraySize(tracked) - 1;
      if(i != last)
         tracked[i] = tracked[last];
      ArrayResize(tracked, last);
      g_tracksDirty = true;
   }
}

//+------------------------------------------------------------------+
void ReleaseAtrCache(void)
{
   for(int i = 0; i < ArraySize(g_atr); i++)
   {
      if(g_atr[i].handle != INVALID_HANDLE)
         IndicatorRelease(g_atr[i].handle);
   }
   ArrayResize(g_atr, 0);
}

//+------------------------------------------------------------------+
int AtrHandle(const string symbol)
{
   for(int i = 0; i < ArraySize(g_atr); i++)
   {
      if(g_atr[i].symbol != symbol)
         continue;
      if(g_atr[i].period == g.atrPeriod && g_atr[i].handle != INVALID_HANDLE)
         return g_atr[i].handle;
      if(g_atr[i].handle != INVALID_HANDLE)
         IndicatorRelease(g_atr[i].handle);
      int replaced = iATR(symbol, PERIOD_CURRENT, g.atrPeriod);
      g_atr[i].handle = replaced;
      g_atr[i].period = g.atrPeriod;
      return replaced;
   }
   int created = iATR(symbol, PERIOD_CURRENT, g.atrPeriod);
   int n = ArraySize(g_atr);
   ArrayResize(g_atr, n + 1);
   g_atr[n].symbol = symbol;
   g_atr[n].period = g.atrPeriod;
   g_atr[n].handle = created;
   return created;
}

//+------------------------------------------------------------------+
double AtrValue(const string symbol)
{
   int handle = AtrHandle(symbol);
   if(handle == INVALID_HANDLE)
      return 0;
   double buf[];
   if(CopyBuffer(handle, 0, 1, 1, buf) != 1)
      return 0;
   if(buf[0] <= 0)
      return 0;
   return buf[0];
}

//+------------------------------------------------------------------+
bool TrailActivated(const string symbol, const double profitDist)
{
   double need = 0;
   if(g.trailMode == TRAIL_DISTANCE)
      need = UnitToPrice(symbol, g.trailActivateDist);
   else
   {
      double atr = AtrValue(symbol);
      if(atr <= 0)
         return false;
      need = atr * g.trailActivateAtr;
   }
   if(need < 0)
      return false;
   return (profitDist + 0.0000000001 >= need);
}

//+------------------------------------------------------------------+
bool TrailStopPrice(const string symbol, const ENUM_POSITION_TYPE posType,
                    const double bid, const double ask, double &price)
{
   if(g.trailMode == TRAIL_DISTANCE)
   {
      double dist = UnitToPrice(symbol, g.trailingDistance);
      if(dist <= 0)
         return false;
      price = (posType == POSITION_TYPE_BUY) ? (bid - dist) : (ask + dist);
      return (price > 0);
   }

   double atr = AtrValue(symbol);
   if(atr <= 0 || g.atrMultiplier <= 0)
      return false;

   if(g.trailMode == TRAIL_ATR)
   {
      double dist = atr * g.atrMultiplier;
      price = (posType == POSITION_TYPE_BUY) ? (bid - dist) : (ask + dist);
      return (price > 0);
   }

   int look = g.trailLookback;
   if(look < 2)
      return false;
   if(posType == POSITION_TYPE_BUY)
   {
      int shift = iHighest(symbol, PERIOD_CURRENT, MODE_HIGH, look, 1);
      if(shift < 0)
         return false;
      price = iHigh(symbol, PERIOD_CURRENT, shift) - atr * g.atrMultiplier;
      return (price > 0);
   }
   int shift = iLowest(symbol, PERIOD_CURRENT, MODE_LOW, look, 1);
   if(shift < 0)
      return false;
   price = iLow(symbol, PERIOD_CURRENT, shift) + atr * g.atrMultiplier;
   return (price > 0);
}

//+------------------------------------------------------------------+
double TrailStepPrice(const string symbol)
{
   if(g.trailMode == TRAIL_DISTANCE)
      return UnitToPrice(symbol, g.trailingStep);
   double atr = AtrValue(symbol);
   if(atr <= 0)
      return 0;
   return atr * g.atrStep;
}

//+------------------------------------------------------------------+
string TrailModeName(void)
{
   if(!g.enableTrailing)
      return "trail off";
   if(g.trailMode == TRAIL_ATR)
      return StringFormat("ATR x%s", DoubleToString(g.atrMultiplier, 2));
   if(g.trailMode == TRAIL_CHANDELIER)
      return "chandelier";
   return (g.distUnit == DIST_PIPS ? "distance pips" : "distance points");
}

//+------------------------------------------------------------------+
string TrailReason(void)
{
   if(g.trailMode == TRAIL_ATR)
      return "Trail ATR";
   if(g.trailMode == TRAIL_CHANDELIER)
      return "Trail Chandelier";
   return "Trail";
}

//+------------------------------------------------------------------+
void CopyInputsToSettings(void)
{
   g.riskMode = InpRiskMode;
   g.riskValue = InpRiskValue;
   g.useEquity = InpUseEquity;
   g.useCurrentPrice = InpUseCurrentPrice;
   g.updateExistingSL = InpUpdateExistingSL;
   g.recalcOnVolumeChange = InpRecalcOnVolumeChange;
   g.splitMode = InpSplitMode;
   g.distUnit = InpDistUnit;
   g.enableTrailing = InpEnableTrailing;
   g.trailMode = InpTrailMode;
   g.trailingDistance = InpTrailingDistance;
   g.trailingStep = InpTrailingStep;
   g.trailActivateDist = InpTrailActivateDist;
   g.atrPeriod = InpAtrPeriod;
   g.atrMultiplier = InpAtrMultiplier;
   g.atrStep = InpAtrStep;
   g.trailActivateAtr = InpTrailActivateAtr;
   g.trailLookback = InpTrailLookback;
   g.enableBreakEven = InpEnableBreakEven;
   g.breakEvenPoints = InpBreakEvenPoints;
   g.breakEvenOffset = InpBreakEvenOffset;
   g.magicNumber = InpMagicNumber;
   g.symbolFilter = InpSymbolFilter;
   g.allSymbols = InpAllSymbols;
   g.minSLPoints = InpMinSLPoints;
   g.maxSLPoints = InpMaxSLPoints;
   g.timerInterval = InpTimerInterval;
   g.costBufferPercent = InpCostBufferPercent;
   g.usePreciseCalc = InpUsePreciseCalc;
}

//+------------------------------------------------------------------+
void SanitizeSettings(void)
{
   if(g.riskMode != RISK_PERCENT && g.riskMode != RISK_FIXED)
      g.riskMode = RISK_PERCENT;
   if(g.splitMode < SPLIT_OFF || g.splitMode > SPLIT_BY_SIZE)
      g.splitMode = SPLIT_EQUAL;
   if(g.distUnit != DIST_POINTS && g.distUnit != DIST_PIPS)
      g.distUnit = DIST_POINTS;
   if(g.trailMode < TRAIL_DISTANCE || g.trailMode > TRAIL_CHANDELIER)
      g.trailMode = TRAIL_ATR;
   if(g.timerInterval < 1)
      g.timerInterval = 1;
   if(g.minSLPoints < 0)
      g.minSLPoints = 0;
   if(g.trailingDistance < 0)
      g.trailingDistance = 0;
   if(g.trailingStep < 0)
      g.trailingStep = 0;
   if(g.trailActivateDist < 0)
      g.trailActivateDist = 0;
   if(g.trailActivateAtr < 0)
      g.trailActivateAtr = 0;
   if(g.atrPeriod < 1)
      g.atrPeriod = 14;
   if(g.atrPeriod > 500)
      g.atrPeriod = 500;
   if(g.atrMultiplier <= 0)
      g.atrMultiplier = 2.0;
   if(g.atrStep < 0)
      g.atrStep = 0;
   if(g.trailLookback < 2)
      g.trailLookback = 14;
   if(g.trailLookback > 500)
      g.trailLookback = 500;
   if(g.breakEvenPoints < 0)
      g.breakEvenPoints = 0;
   if(g.breakEvenOffset < 0)
      g.breakEvenOffset = 0;
   if(g.costBufferPercent < 0)
      g.costBufferPercent = 0;
   if(g.costBufferPercent > 90)
      g.costBufferPercent = 90;
   if(g.maxSLPoints < g.minSLPoints)
      g.maxSLPoints = g.minSLPoints;
}

//+------------------------------------------------------------------+
void ParseSymbolFilter(void)
{
   ArrayResize(symbolsFilter, 0);
   if(StringLen(g.symbolFilter) == 0)
      return;

   string parts[];
   int count = StringSplit(g.symbolFilter, ',', parts);
   for(int i = 0; i < count; i++)
   {
      string t = parts[i];
      StringTrimLeft(t);
      StringTrimRight(t);
      if(StringLen(t) == 0)
         continue;
      StringToUpper(t);
      int n = ArraySize(symbolsFilter);
      ArrayResize(symbolsFilter, n + 1);
      symbolsFilter[n] = t;
   }
}

//+------------------------------------------------------------------+
void ApplyTimer(void)
{
   EventKillTimer();
   EventSetTimer(MathMax(1, g.timerInterval));
}

//+------------------------------------------------------------------+
