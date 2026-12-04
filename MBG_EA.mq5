//+------------------------------------------------------------------+
//| MBG_EA.mq5                                                      |
//| Momentum BreakOut Gold (MBG) - EA XAUUSD M5: breakout "kotak     |
//| 06.00-11.00 WIB". Pasangan dari indikator MBG.mq5.              |
//|                                                                  |
//| ATURAN                                                           |
//|  1. Kotak = high & low M5 pada jendela kotak (waktu server).     |
//|  2. Mulai jam "mulai cari": candle M5 PERTAMA yang CLOSE di luar |
//|     kotak -> close di atas = BUY, di bawah = SELL (entry market  |
//|     di open bar berikutnya). Hanya candle pertama itu; bila      |
//|     dilewati (filter spread, lot terlalu kecil, dll) hari ini    |
//|     tidak ada percobaan kedua.                                   |
//|  3. SL di sisi seberang kotak, TP = SL x RR (bawaan RR 1:1).     |
//|  4. Posisi ditutup paksa pada jam tutup bila belum kena SL/TP.   |
//|  5. Maksimal 1 transaksi per hari.                               |
//|                                                                  |
//| WAKTU: semua jam = WAKTU SERVER BROKER. Nilai bawaan (kotak      |
//| 01:00-06:00, mulai 06:15, tutup 22:00) = 06.00-11.00 / 11.15 /   |
//| 03.00 WIB musim dingin, dan 05.00-10.00 / 10.15 / 02.00 WIB      |
//| musim panas AS, untuk broker GMT+2/GMT+3 yang mengikuti DST AS.  |
//| Broker lain: sesuaikan jam. Pasang hanya di chart XAUUSD M5.     |
//|                                                                  |
//| Bukan jaminan profit. Belum dikompilasi di MetaEditor oleh       |
//| penulis. Compile (F7), uji di Strategy Tester dan akun demo      |
//| sebelum akun real.                                               |
//+------------------------------------------------------------------+
#property copyright "Momentum BreakOut Gold (MBG)"
#property version   "1.10"
#property strict

#include <Trade/Trade.mqh>

//--- identitas
input long   InpMagic            = 26120201;  // Magic number
//--- risiko
input double InpRiskPercent      = 1.0;       // Risiko per trade (% balance)
input double InpMaxDailyLossPct  = 3.0;       // Batas rugi harian (% balance), 0 = nonaktif
input double InpDailyProfitPct   = 0.0;       // Target profit harian (% balance), 0 = nonaktif; berhenti entry bila tercapai
input int    InpMaxTradesPerDay  = 1;         // Maks entry per hari (bawaan: 1)
//--- jam (waktu server broker)
input int    InpBoxStartHour     = 1;         // Kotak mulai: jam
input int    InpBoxStartMin      = 0;         // Kotak mulai: menit
input int    InpBoxEndHour       = 6;         // Kotak selesai: jam
input int    InpBoxEndMin        = 0;         // Kotak selesai: menit
input int    InpScanStartHour    = 6;         // Mulai cari breakout: jam
input int    InpScanStartMin     = 15;        // Mulai cari breakout: menit
input int    InpCloseHour        = 22;        // Tutup paksa posisi: jam
input int    InpCloseMin         = 0;         // Tutup paksa posisi: menit
//--- SL / TP
input double InpRR               = 1.0;       // TP = SL x RR (bawaan: 1:1)
input double InpMaxSlPrice       = 0.0;       // Lewati hari bila jarak SL > nilai ini (harga, mis. 30.0 = $30); 0 = nonaktif
//--- filter
input int    InpMaxSpreadPoints  = 50;        // Spread maksimum (poin)
input int    InpDeviation        = 30;        // Deviation/slippage (poin)

CTrade   trade;
datetime g_lastBar = 0;
int      g_boxStart, g_boxEnd, g_scanStart, g_closeT;   // detik sejak 00:00 server

//+------------------------------------------------------------------+
int OnInit()
{
   if(_Period != PERIOD_M5)
   {
      Print("EA ini hanya untuk chart M5 (timeframe rancangan strategi).");
      return INIT_FAILED;
   }
   if(InpRiskPercent <= 0.0 || InpRiskPercent > 10.0)
   {
      Print("InpRiskPercent harus di antara 0 dan 10");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpRR <= 0.0 || InpMaxTradesPerDay < 1)
   {
      Print("InpRR harus > 0 dan InpMaxTradesPerDay >= 1");
      return INIT_PARAMETERS_INCORRECT;
   }

   g_boxStart  = InpBoxStartHour*3600  + InpBoxStartMin*60;
   g_boxEnd    = InpBoxEndHour*3600    + InpBoxEndMin*60;
   g_scanStart = InpScanStartHour*3600 + InpScanStartMin*60;
   g_closeT    = InpCloseHour*3600     + InpCloseMin*60;
   if(g_boxEnd <= g_boxStart || g_scanStart < g_boxEnd || g_closeT <= g_scanStart)
   {
      Print("Jam tidak valid: kotak mulai < kotak selesai <= mulai cari < tutup.");
      return INIT_PARAMETERS_INCORRECT;
   }

   trade.SetExpertMagicNumber(InpMagic);
   trade.SetDeviationInPoints(InpDeviation);
   trade.SetTypeFillingBySymbol(_Symbol);
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason) { }

//+------------------------------------------------------------------+
bool IsNewBar()
{
   datetime t = iTime(_Symbol, _Period, 0);
   if(t == 0 || t == g_lastBar)
      return false;
   g_lastBar = t;
   return true;
}

bool SpreadOk()
{
   long sp = SymbolInfoInteger(_Symbol, SYMBOL_SPREAD);
   return (sp >= 0 && sp <= InpMaxSpreadPoints);
}

int SecondsOfDay(datetime t) { return (int)(t % 86400); }

bool HasOpenPosition()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(PositionGetInteger(POSITION_MAGIC) == InpMagic &&
         PositionGetString(POSITION_SYMBOL) == _Symbol)
         return true;
   }
   return false;
}

// Tutup paksa posisi EA ini pada/setelah jam tutup
void CloseAtTime()
{
   if(SecondsOfDay(TimeCurrent()) < g_closeT) return;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol)  continue;
      if(!trade.PositionClose(ticket))
         PrintFormat("Gagal menutup #%I64u: retcode=%u (%s)", ticket,
                     trade.ResultRetcode(), trade.ResultRetcodeDescription());
   }
}

// Untung/rugi hari ini milik EA ini: deal tertutup + posisi terbuka
double DailyPnL()
{
   double pnl = 0.0;
   datetime dayStart = iTime(_Symbol, PERIOD_D1, 0);
   if(HistorySelect(dayStart, TimeCurrent()))
   {
      for(int i = HistoryDealsTotal() - 1; i >= 0; i--)
      {
         ulong t = HistoryDealGetTicket(i);
         if(t == 0) continue;
         if(HistoryDealGetInteger(t, DEAL_MAGIC) != InpMagic) continue;
         if(HistoryDealGetString(t, DEAL_SYMBOL) != _Symbol)  continue;
         pnl += HistoryDealGetDouble(t, DEAL_PROFIT)
              + HistoryDealGetDouble(t, DEAL_SWAP)
              + HistoryDealGetDouble(t, DEAL_COMMISSION);
      }
   }
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol)  continue;
      pnl += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
   }
   return pnl;
}

int TradesToday()
{
   int n = 0;
   datetime dayStart = iTime(_Symbol, PERIOD_D1, 0);
   if(!HistorySelect(dayStart, TimeCurrent()))
      return 0;
   for(int i = HistoryDealsTotal() - 1; i >= 0; i--)
   {
      ulong t = HistoryDealGetTicket(i);
      if(t == 0) continue;
      if(HistoryDealGetInteger(t, DEAL_MAGIC) != InpMagic) continue;
      if(HistoryDealGetString(t, DEAL_SYMBOL) != _Symbol)  continue;
      if(HistoryDealGetInteger(t, DEAL_ENTRY) == DEAL_ENTRY_IN) n++;
   }
   return n;
}

bool DailyLossHit()
{
   if(InpMaxDailyLossPct <= 0.0)
      return false;
   double limit = -AccountInfoDouble(ACCOUNT_BALANCE) * InpMaxDailyLossPct / 100.0;
   return (DailyPnL() <= limit);
}

// Target profit harian tercapai (untung hari ini >= % dari balance)
bool DailyProfitHit()
{
   if(InpDailyProfitPct <= 0.0)
      return false;
   double target = AccountInfoDouble(ACCOUNT_BALANCE) * InpDailyProfitPct / 100.0;
   return (DailyPnL() >= target);
}

// Lot dari risiko % balance dan jarak SL. 0 bila di bawah lot minimum
// (tidak dibulatkan ke atas agar risiko tidak melebihi batas).
double CalcLot(double slDistance)
{
   double tickSize  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   double tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE_LOSS);
   if(tickValue <= 0.0)
      tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   if(tickSize <= 0.0 || tickValue <= 0.0 || slDistance <= 0.0)
      return 0.0;

   double riskMoney  = AccountInfoDouble(ACCOUNT_BALANCE) * InpRiskPercent / 100.0;
   double lossPerLot = slDistance / tickSize * tickValue;
   double lot        = riskMoney / lossPerLot;

   double step   = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double minLot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxLot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   if(step <= 0.0) return 0.0;

   lot = MathFloor(lot / step + 1e-9) * step;
   if(lot < minLot) return 0.0;
   if(lot > maxLot) lot = maxLot;
   return NormalizeDouble(lot, 2);
}

//+------------------------------------------------------------------+
// High/low kotak hari ini. false bila data kotak tidak lengkap.
bool GetBox(datetime dayStart, double &hi, double &lo)
{
   MqlRates r[];
   int n = CopyRates(_Symbol, PERIOD_M5, dayStart + g_boxStart, dayStart + g_boxEnd - 1, r);
   int expected = (g_boxEnd - g_boxStart) / 300;
   if(n <= 0 || n < expected / 2) return false;    // data kotak terlalu sedikit
   hi = -DBL_MAX; lo = DBL_MAX;
   for(int i = 0; i < n; i++)
   {
      if(r[i].high > hi) hi = r[i].high;
      if(r[i].low  < lo) lo = r[i].low;
   }
   return (hi > lo);
}

// +1 BUY, -1 SELL, 0 tidak ada. Sinyal hanya bila bar tertutup terakhir (bar 1)
// adalah candle PERTAMA setelah "mulai cari" yang close di luar kotak.
int GetSignal(double &boxHi, double &boxLo)
{
   datetime now      = TimeCurrent();
   datetime dayStart = now - SecondsOfDay(now);

   if(SecondsOfDay(now) < g_scanStart || SecondsOfDay(now) >= g_closeT) return 0;
   if(!GetBox(dayStart, boxHi, boxLo)) return 0;

   MqlRates r[];
   int n = CopyRates(_Symbol, PERIOD_M5, dayStart + g_scanStart, now, r);
   if(n <= 0) return 0;
   if(r[n-1].time == iTime(_Symbol, PERIOD_M5, 0)) n--;   // buang bar yang masih berjalan
   if(n <= 0) return 0;

   for(int i = 0; i < n; i++)
   {
      int dir = 0;
      if(r[i].close > boxHi)      dir = +1;
      else if(r[i].close < boxLo) dir = -1;
      if(dir == 0) continue;
      // candle pertama di luar kotak: hanya valid bila itu bar yang baru tertutup
      return (i == n - 1) ? dir : 0;
   }
   return 0;
}

//+------------------------------------------------------------------+
void OnTick()
{
   CloseAtTime();                          // cek tiap tick (murah)

   if(!IsNewBar())            return;      // keputusan entry hanya di bar baru
   if(HasOpenPosition())      return;
   if(TradesToday() >= InpMaxTradesPerDay) return;
   if(DailyLossHit())         return;
   if(DailyProfitHit())       return;

   double hi = 0.0, lo = 0.0;
   int sig = GetSignal(hi, lo);
   if(sig == 0) return;

   // Candle pertama di luar kotak sudah muncul: bila disaring di bawah, hari ini dilewati.
   if(!SpreadOk())
   {
      Print("Spread terlalu besar; sinyal hari ini dilewati");
      return;
   }

   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double minDist = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;

   double entry  = (sig > 0) ? ask : bid;
   double slPx   = (sig > 0) ? lo  : hi;                 // sisi seberang kotak
   double slDist = MathAbs(entry - slPx);

   if(slDist <= 0.0 || slDist < minDist)
   {
      Print("Jarak SL tidak valid/di bawah stops level; entry dilewati");
      return;
   }
   if(InpMaxSlPrice > 0.0 && slDist > InpMaxSlPrice)
   {
      PrintFormat("Jarak SL %.2f > batas %.2f; hari ini dilewati", slDist, InpMaxSlPrice);
      return;
   }

   double tpDist = slDist * InpRR;
   if(tpDist < minDist) tpDist = minDist;

   double lot = CalcLot(slDist);
   if(lot <= 0.0)
   {
      Print("Lot di bawah minimum untuk risiko ", InpRiskPercent, "%; entry dilewati");
      return;
   }

   ENUM_ORDER_TYPE ot = (sig > 0) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   double margin = 0.0;
   if(!OrderCalcMargin(ot, _Symbol, lot, entry, margin) ||
      margin > AccountInfoDouble(ACCOUNT_MARGIN_FREE))
   {
      Print("Margin bebas tidak cukup; entry dilewati");
      return;
   }

   bool ok;
   if(sig > 0)
   {
      double sl = NormalizeDouble(ask - slDist, _Digits);
      double tp = NormalizeDouble(ask + tpDist, _Digits);
      ok = trade.Buy(lot, _Symbol, ask, sl, tp, "MBG buy");
   }
   else
   {
      double sl = NormalizeDouble(bid + slDist, _Digits);
      double tp = NormalizeDouble(bid - tpDist, _Digits);
      ok = trade.Sell(lot, _Symbol, bid, sl, tp, "MBG sell");
   }

   if(!ok)
      PrintFormat("Order gagal: retcode=%u (%s)", trade.ResultRetcode(), trade.ResultRetcodeDescription());
}
//+------------------------------------------------------------------+
