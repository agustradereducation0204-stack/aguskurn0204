//+------------------------------------------------------------------+
//| GoldLondonBreakoutEA.mq5                                         |
//| EA XAUUSD M30: "Breakout London" + SMA 50 + trailing stop        |
//| (rule dari video Trade By Data). Pasangan dari indikator         |
//| GoldLondonBreakout.mq5.                                          |
//|                                                                  |
//| ATURAN                                                           |
//|  1. Kotak = high & low M30 pada jendela kotak (waktu server).    |
//|  2. Setelah kotak selesai: close candle kotak terakhir di ATAS   |
//|     SMA 50 -> BUY STOP di high kotak; di BAWAH -> SELL STOP di   |
//|     low kotak. (Filter SMA bisa dimatikan: dua order, satu kena  |
//|     -> yang lain dihapus.)                                       |
//|  3. SL di sisi seberang kotak. Lot dari risiko (bawaan 1% balance|
//|     atau nominal tetap, mis. $100 seperti di video).             |
//|  4. Trailing stop: SL digeser ke low terendah 3 candle tertutup  |
//|     terakhir (BUY) / high tertinggi 3 candle (SELL), hanya       |
//|     searah profit. Tidak ada TP tetap.                           |
//|  5. Semua posisi/order ditutup pada jam tutup (bawaan akhir hari |
//|     server = 05.00 WIB musim dingin / 04.00 WIB musim panas).    |
//|  6. Maksimal 1 trade per hari.                                   |
//|                                                                  |
//| WAKTU: semua jam = WAKTU SERVER BROKER. Bawaan (kotak 06:00-     |
//| 10:00, tutup 24:00) = 11.00-15.00 / 05.00 WIB musim dingin dan   |
//| 10.00-14.00 / 04.00 WIB musim panas AS, untuk broker GMT+2/+3    |
//| yang mengikuti DST AS. Broker lain: sesuaikan jam.               |
//|                                                                  |
//| Bila saat order dipasang harga sudah menembus level kotak, EA    |
//| masuk market (setara stop yang sudah tersentuh).                 |
//|                                                                  |
//| Bukan jaminan profit. Belum dikompilasi di MetaEditor oleh       |
//| penulis. Compile (F7), uji di Strategy Tester dan akun demo      |
//| sebelum akun real. Pasang hanya di XAUUSD M30.                   |
//+------------------------------------------------------------------+
#property copyright "Trade By Data - rule dari video"
#property version   "1.00"
#property strict

#include <Trade/Trade.mqh>

//--- identitas
input long   InpMagic            = 26120202;  // Magic number
//--- risiko
input double InpRiskPercent      = 1.0;       // Risiko per trade (% balance)
input double InpRiskMoney        = 0.0;       // Risiko nominal per trade (mis. 100); >0 menggantikan persen
input double InpMaxDailyLossPct  = 3.0;       // Batas rugi harian (% balance), 0 = nonaktif
input int    InpMaxTradesPerDay  = 1;         // Maks entry per hari (video: 1)
//--- strategi
input int    InpSmaPeriod        = 50;        // Periode SMA
input bool   InpUseSmaFilter     = true;      // Filter SMA (atas=BUY, bawah=SELL)
input int    InpTrailBars        = 3;         // Trailing: jumlah candle
input double InpMaxSlPrice       = 0.0;       // Lewati hari bila jarak SL > nilai ini (harga); 0 = nonaktif
//--- jam (waktu server broker)
input int    InpBoxStartHour     = 6;         // Kotak mulai: jam
input int    InpBoxStartMin      = 0;         // Kotak mulai: menit
input int    InpBoxEndHour       = 10;        // Kotak selesai: jam
input int    InpBoxEndMin        = 0;         // Kotak selesai: menit
input int    InpCloseHour        = 24;        // Tutup semua: jam (24 = akhir hari)
input int    InpCloseMin         = 0;         // Tutup semua: menit
//--- filter
input int    InpMaxSpreadPoints  = 50;        // Spread maksimum saat memasang order (poin)
input int    InpDeviation        = 30;        // Deviation/slippage (poin)

CTrade   trade;
int      hSma = INVALID_HANDLE;
datetime g_lastBar = 0;
long     g_doneDay = -1;                      // hari server yang sudah diproses (order dipasang / sengaja dilewati)
int      g_boxStart, g_boxEnd, g_closeT;

//+------------------------------------------------------------------+
int OnInit()
{
   if(_Period != PERIOD_M30)
   {
      Print("EA ini hanya untuk chart M30 (sesuai rule video).");
      return INIT_FAILED;
   }
   if(InpRiskPercent <= 0.0 || InpRiskPercent > 10.0 || InpRiskMoney < 0.0)
   {
      Print("InpRiskPercent harus 0-10 dan InpRiskMoney >= 0");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpSmaPeriod < 2 || InpTrailBars < 1 || InpMaxTradesPerDay < 1)
   {
      Print("InpSmaPeriod >= 2, InpTrailBars >= 1, InpMaxTradesPerDay >= 1");
      return INIT_PARAMETERS_INCORRECT;
   }

   g_boxStart = InpBoxStartHour*3600 + InpBoxStartMin*60;
   g_boxEnd   = InpBoxEndHour*3600   + InpBoxEndMin*60;
   g_closeT   = InpCloseHour*3600    + InpCloseMin*60;
   if(g_boxEnd <= g_boxStart || g_closeT <= g_boxEnd || g_closeT > 86400)
   {
      Print("Jam tidak valid: kotak mulai < kotak selesai < tutup <= 24:00.");
      return INIT_PARAMETERS_INCORRECT;
   }

   hSma = iMA(_Symbol, PERIOD_M30, InpSmaPeriod, 0, MODE_SMA, PRICE_CLOSE);
   if(hSma == INVALID_HANDLE)
   {
      Print("Gagal membuat handle SMA, error ", GetLastError());
      return INIT_FAILED;
   }

   trade.SetExpertMagicNumber(InpMagic);
   trade.SetDeviationInPoints(InpDeviation);
   trade.SetTypeFillingBySymbol(_Symbol);
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   if(hSma != INVALID_HANDLE) IndicatorRelease(hSma);
}

//+------------------------------------------------------------------+
bool IsNewBar()
{
   datetime t = iTime(_Symbol, _Period, 0);
   if(t == 0 || t == g_lastBar)
      return false;
   g_lastBar = t;
   return true;
}

int  SecondsOfDay(datetime t) { return (int)(t % 86400); }
long DayKey(datetime t)       { return (long)(t / 86400); }

bool SpreadOk()
{
   long sp = SymbolInfoInteger(_Symbol, SYMBOL_SPREAD);
   return (sp >= 0 && sp <= InpMaxSpreadPoints);
}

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

bool HasPendingOrder()
{
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0) continue;
      if(OrderGetInteger(ORDER_MAGIC) == InpMagic &&
         OrderGetString(ORDER_SYMBOL) == _Symbol)
         return true;
   }
   return false;
}

void DeletePendingOrders()
{
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0) continue;
      if(OrderGetInteger(ORDER_MAGIC) != InpMagic) continue;
      if(OrderGetString(ORDER_SYMBOL) != _Symbol)  continue;
      if(!trade.OrderDelete(ticket))
         PrintFormat("Gagal hapus order #%I64u: retcode=%u (%s)", ticket,
                     trade.ResultRetcode(), trade.ResultRetcodeDescription());
   }
}

// Tutup posisi + hapus order yang melewati jam tutup / hari server sudah berganti
void CloseAtTime()
{
   datetime now = TimeCurrent();
   bool pastClose = (g_closeT < 86400 && SecondsOfDay(now) >= g_closeT);

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol)  continue;
      datetime pt = (datetime)PositionGetInteger(POSITION_TIME);
      if(pastClose || DayKey(pt) != DayKey(now))
      {
         if(!trade.PositionClose(ticket))
            PrintFormat("Gagal menutup #%I64u: retcode=%u (%s)", ticket,
                        trade.ResultRetcode(), trade.ResultRetcodeDescription());
      }
   }
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0) continue;
      if(OrderGetInteger(ORDER_MAGIC) != InpMagic) continue;
      if(OrderGetString(ORDER_SYMBOL) != _Symbol)  continue;
      datetime ot = (datetime)OrderGetInteger(ORDER_TIME_SETUP);
      if(pastClose || DayKey(ot) != DayKey(now))
         trade.OrderDelete(ticket);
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

// Lot dari risiko (% balance atau nominal) dan jarak SL. 0 bila di bawah lot minimum
// (tidak dibulatkan ke atas agar risiko tidak melebihi batas).
double CalcLot(double slDistance)
{
   double tickSize  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   double tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE_LOSS);
   if(tickValue <= 0.0)
      tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   if(tickSize <= 0.0 || tickValue <= 0.0 || slDistance <= 0.0)
      return 0.0;

   double riskMoney  = (InpRiskMoney > 0.0) ? InpRiskMoney
                                            : AccountInfoDouble(ACCOUNT_BALANCE) * InpRiskPercent / 100.0;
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
// High/low kotak hari ini (M30). false bila data kotak tidak lengkap.
bool GetBox(datetime dayStart, double &hi, double &lo)
{
   MqlRates r[];
   int n = CopyRates(_Symbol, PERIOD_M30, dayStart + g_boxStart, dayStart + g_boxEnd - 1, r);
   int expected = (g_boxEnd - g_boxStart) / 1800;
   if(n <= 0 || n < expected / 2) return false;
   hi = -DBL_MAX; lo = DBL_MAX;
   for(int i = 0; i < n; i++)
   {
      if(r[i].high > hi) hi = r[i].high;
      if(r[i].low  < lo) lo = r[i].low;
   }
   return (hi > lo);
}

// Sisi hari ini: +1 BUY, -1 SELL, 0 = keduanya (filter off), 2 = tidak ada sisi
int GetSide(datetime dayStart)
{
   if(!InpUseSmaFilter) return 0;
   int shift = iBarShift(_Symbol, PERIOD_M30, dayStart + g_boxEnd - 1800, false);
   if(shift < 0) return 2;
   double sma[1];
   if(CopyBuffer(hSma, 0, shift, 1, sma) != 1) return 2;
   double c = iClose(_Symbol, PERIOD_M30, shift);
   if(c > sma[0]) return +1;
   if(c < sma[0]) return -1;
   return 2;
}

//+------------------------------------------------------------------+
// Pasang satu sisi (pending stop, atau market bila level sudah tertembus).
// Mengembalikan true bila order diterima broker.
bool PlaceSide(int dir, double hi, double lo)
{
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double minDist = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;

   double level = (dir > 0) ? hi : lo;
   double slPx  = (dir > 0) ? lo : hi;
   bool market  = (dir > 0) ? (ask >= level) : (bid <= level);
   double entry = market ? ((dir > 0) ? ask : bid) : level;
   double slDist = MathAbs(entry - slPx);

   if(slDist <= 0.0 || slDist < minDist)
   {
      Print("Jarak SL tidak valid/di bawah stops level; sisi dilewati");
      return false;
   }
   if(InpMaxSlPrice > 0.0 && slDist > InpMaxSlPrice)
   {
      PrintFormat("Jarak SL %.2f > batas %.2f; sisi dilewati", slDist, InpMaxSlPrice);
      return false;
   }

   double lot = CalcLot(slDist);
   if(lot <= 0.0)
   {
      Print("Lot di bawah minimum untuk risiko yang diminta; sisi dilewati");
      return false;
   }

   ENUM_ORDER_TYPE ot = (dir > 0) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   double margin = 0.0;
   if(!OrderCalcMargin(ot, _Symbol, lot, entry, margin) ||
      margin > AccountInfoDouble(ACCOUNT_MARGIN_FREE))
   {
      Print("Margin bebas tidak cukup; sisi dilewati");
      return false;
   }

   double sl = NormalizeDouble(slPx, _Digits);
   bool ok;
   if(market)
      ok = (dir > 0) ? trade.Buy(lot, _Symbol, ask, sl, 0.0, "GLB buy")
                     : trade.Sell(lot, _Symbol, bid, sl, 0.0, "GLB sell");
   else
   {
      double px = NormalizeDouble(level, _Digits);
      // stop order harus berjarak minimal stops level dari harga pasar
      if(dir > 0 && px - ask < minDist) { Print("Buy stop terlalu dekat harga; sisi dilewati"); return false; }
      if(dir < 0 && bid - px < minDist) { Print("Sell stop terlalu dekat harga; sisi dilewati"); return false; }
      ok = (dir > 0) ? trade.BuyStop(lot, px, _Symbol, sl, 0.0, ORDER_TIME_GTC, 0, "GLB buy stop")
                     : trade.SellStop(lot, px, _Symbol, sl, 0.0, ORDER_TIME_GTC, 0, "GLB sell stop");
   }
   if(!ok)
      PrintFormat("Order gagal: retcode=%u (%s)", trade.ResultRetcode(), trade.ResultRetcodeDescription());
   return ok;
}

// Trailing: SL ke low terendah N candle tertutup (BUY) / high tertinggi (SELL), hanya searah profit
void TrailStops()
{
   double minDist = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol)  continue;

      // trailing baru berlaku setelah candle tempat entry tertutup
      if((datetime)PositionGetInteger(POSITION_TIME) >= iTime(_Symbol, _Period, 0)) continue;

      long   type = PositionGetInteger(POSITION_TYPE);
      double curSl = PositionGetDouble(POSITION_SL);
      double tp    = PositionGetDouble(POSITION_TP);
      double newSl = 0.0;

      if(type == POSITION_TYPE_BUY)
      {
         double t = DBL_MAX;
         for(int k = 1; k <= InpTrailBars; k++) t = MathMin(t, iLow(_Symbol, _Period, k));
         t = NormalizeDouble(t, _Digits);
         if(t > curSl && bid - t >= minDist) newSl = t;
      }
      else
      {
         double t = -DBL_MAX;
         for(int k = 1; k <= InpTrailBars; k++) t = MathMax(t, iHigh(_Symbol, _Period, k));
         t = NormalizeDouble(t, _Digits);
         if((curSl == 0.0 || t < curSl) && t - ask >= minDist) newSl = t;
      }

      if(newSl > 0.0 && !trade.PositionModify(ticket, newSl, tp))
         PrintFormat("Gagal geser SL #%I64u: retcode=%u (%s)", ticket,
                     trade.ResultRetcode(), trade.ResultRetcodeDescription());
   }
}

//+------------------------------------------------------------------+
void OnTick()
{
   CloseAtTime();                                  // cek tiap tick (murah)

   // OCO untuk mode dua sisi: begitu ada posisi, hapus order lawan
   if(HasOpenPosition() && HasPendingOrder())
      DeletePendingOrders();

   if(!IsNewBar()) return;                         // keputusan hanya di bar baru

   if(HasOpenPosition())
   {
      TrailStops();
      return;
   }
   if(HasPendingOrder())                      return;

   datetime now = TimeCurrent();
   int sod = SecondsOfDay(now);
   if(sod < g_boxEnd || sod >= g_closeT)      return;   // hanya setelah kotak selesai
   if(g_doneDay == DayKey(now))               return;   // hari ini sudah diproses
   if(TradesToday() >= InpMaxTradesPerDay)    return;
   if(DailyLossHit())                         return;

   datetime dayStart = now - sod;
   double hi = 0.0, lo = 0.0;
   if(!GetBox(dayStart, hi, lo))              return;   // data kotak belum lengkap

   if(!SpreadOk())
   {
      Print("Spread terlalu besar; mencoba lagi di bar berikutnya");
      return;
   }

   int side = GetSide(dayStart);
   g_doneDay = DayKey(now);                            // sejak sini hari ini hanya satu kali percobaan
   if(side == 2)
   {
      Print("Tidak ada sisi (close = SMA / data SMA kosong); hari ini dilewati");
      return;
   }

   if(side == 0)       // filter off: dua sisi
   {
      PlaceSide(+1, hi, lo);
      PlaceSide(-1, hi, lo);
   }
   else
      PlaceSide(side, hi, lo);
}
//+------------------------------------------------------------------+
