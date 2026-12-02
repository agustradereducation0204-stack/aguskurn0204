//+------------------------------------------------------------------+
//| MatrixBreakoutEA.mq5                                             |
//| EA "Matrix Breakout" USDJPY M15 (rule video Trade By Data,       |
//| mengacu pada artikel MQL5 "Matrix Breakout Pro"). Pasangan dari  |
//| indikator MatrixBreakout.mq5.                                    |
//|                                                                  |
//| ATURAN                                                           |
//|  1. Kotak = high & low 08.00-15.00 WIB (= 01:00-08:00 GMT).      |
//|  2. Pukul 15.00 WIB pasang BUY STOP di high dan SELL STOP di     |
//|     low. DUA-DUANYA BOLEH KENA (tidak saling membatalkan).       |
//|  3. SL di sisi seberang kotak. Lot dari risiko (bawaan 1% balance|
//|     atau nominal tetap, mis. $100 seperti di video). Tanpa TP.   |
//|  4. Semua posisi/order ditutup 03.00 WIB (= 20:00 GMT).          |
//|  5. Jam acuan GMT, jadi saat DST AS/Eropa jam server broker      |
//|     bergeser 1 jam sedangkan jam GMT tetap.                      |
//|                                                                  |
//| WAKTU: input dalam GMT. Isi InpServerGmtWinter = selisih jam     |
//| server broker terhadap GMT saat musim dingin (mis. 2). Bila      |
//| InpBrokerUsDst=true, offset otomatis +1 saat DST AS (Minggu     |
//| ke-2 Maret s/d Minggu ke-1 November, per hari).                  |
//|                                                                  |
//| Bila saat order dipasang harga sudah menembus level, EA masuk    |
//| market untuk sisi itu (setara stop yang sudah tersentuh).        |
//|                                                                  |
//| Video hanya menguji USDJPY; EA bisa dipasang di simbol lain      |
//| tetapi hasilnya tidak otomatis sama. Bukan jaminan profit.       |
//| Belum dikompilasi di MetaEditor oleh penulis. Compile (F7), uji  |
//| di Strategy Tester dan akun demo sebelum akun real.              |
//+------------------------------------------------------------------+
#property copyright "Trade By Data - rule dari video"
#property version   "1.00"
#property strict

#include <Trade/Trade.mqh>

//--- identitas
input long   InpMagic            = 26120203;  // Magic number
//--- risiko
input double InpRiskPercent      = 1.0;       // Risiko per trade (% balance)
input double InpRiskMoney        = 0.0;       // Risiko nominal per trade (mis. 100); >0 menggantikan persen
input double InpMaxDailyLossPct  = 3.0;       // Batas rugi harian (% balance), 0 = nonaktif
//--- strategi
input bool   InpTradeBuy         = true;      // Pasang BUY STOP
input bool   InpTradeSell        = true;      // Pasang SELL STOP
input double InpMaxSlPrice       = 0.0;       // Lewati sisi bila jarak SL > nilai ini (harga); 0 = nonaktif
//--- jam (GMT)
input int    InpRangeStartGmt    = 1;         // Kotak mulai (jam GMT)  = 08.00 WIB
input int    InpRangeEndGmt      = 8;         // Kotak selesai (jam GMT) = 15.00 WIB
input int    InpEndGmt           = 20;        // Tutup semua (jam GMT)  = 03.00 WIB
input int    InpServerGmtWinter  = 2;         // Selisih jam server vs GMT saat musim dingin
input bool   InpBrokerUsDst      = true;      // Server broker +1 jam saat DST AS
//--- filter
input int    InpMaxSpreadPoints  = 30;        // Spread maksimum saat memasang order (poin)
input int    InpDeviation        = 20;        // Deviation/slippage (poin)

CTrade   trade;
datetime g_lastBar = 0;
long     g_doneDay = -1;       // hari server yang sudah diproses

//+------------------------------------------------------------------+
// DST AS: Minggu ke-2 Maret s/d Minggu ke-1 November (per hari)
bool UsDst(datetime t)
{
   MqlDateTime d;
   TimeToStruct(t, d);
   int year = d.year;

   datetime mar1 = StringToTime(StringFormat("%04d.03.01", year));
   TimeToStruct(mar1, d);
   int firstSunMar = 1 + ((7 - d.day_of_week) % 7);
   datetime start = mar1 + (datetime)((firstSunMar + 7 - 1) * 86400);

   datetime nov1 = StringToTime(StringFormat("%04d.11.01", year));
   TimeToStruct(nov1, d);
   int firstSunNov = 1 + ((7 - d.day_of_week) % 7);
   datetime end = nov1 + (datetime)((firstSunNov - 1) * 86400);

   return (t >= start && t < end);
}

int OffsetFor(datetime t)
{
   int off = InpServerGmtWinter;
   if(InpBrokerUsDst && UsDst(t)) off++;
   return off;
}

int  SecondsOfDay(datetime t) { return (int)(t % 86400); }
long DayKey(datetime t)       { return (long)(t / 86400); }

//+------------------------------------------------------------------+
int OnInit()
{
   if(_Period != PERIOD_M15)
   {
      Print("EA ini hanya untuk chart M15 (sesuai rule video).");
      return INIT_FAILED;
   }
   if(InpRiskPercent <= 0.0 || InpRiskPercent > 10.0 || InpRiskMoney < 0.0)
   {
      Print("InpRiskPercent harus 0-10 dan InpRiskMoney >= 0");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(!InpTradeBuy && !InpTradeSell)
   {
      Print("Aktifkan minimal satu sisi (BUY/SELL).");
      return INIT_PARAMETERS_INCORRECT;
   }
   int minOff = InpServerGmtWinter;
   int maxOff = InpServerGmtWinter + (InpBrokerUsDst ? 1 : 0);
   if(InpRangeEndGmt <= InpRangeStartGmt || InpEndGmt <= InpRangeEndGmt ||
      InpRangeStartGmt + minOff < 0 || InpEndGmt + maxOff > 24)
   {
      Print("Jam tidak valid: mulai < selesai < tutup (GMT) dan hasil konversi server harus dalam 00:00-24:00.");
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

// Tutup posisi + hapus order bila lewat jam tutup atau hari server sudah berganti
void CloseAtTime()
{
   datetime now = TimeCurrent();
   int closeT = (InpEndGmt + OffsetFor(now)) * 3600;
   bool pastClose = (SecondsOfDay(now) >= closeT);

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
// High/low kotak hari ini (M15). false bila data kotak tidak lengkap.
bool GetBox(datetime dayStart, int bs, int be, double &hi, double &lo)
{
   MqlRates r[];
   int n = CopyRates(_Symbol, PERIOD_M15, dayStart + bs, dayStart + be - 1, r);
   int expected = (be - bs) / 900;
   if(n <= 0 || n < expected / 2) return false;
   hi = -DBL_MAX; lo = DBL_MAX;
   for(int i = 0; i < n; i++)
   {
      if(r[i].high > hi) hi = r[i].high;
      if(r[i].low  < lo) lo = r[i].low;
   }
   return (hi > lo);
}

// Pasang satu sisi (pending stop, atau market bila level sudah tertembus).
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
      PrintFormat("Jarak SL %.3f > batas %.3f; sisi dilewati", slDist, InpMaxSlPrice);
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
      ok = (dir > 0) ? trade.Buy(lot, _Symbol, ask, sl, 0.0, "MBO buy")
                     : trade.Sell(lot, _Symbol, bid, sl, 0.0, "MBO sell");
   else
   {
      double px = NormalizeDouble(level, _Digits);
      if(dir > 0 && px - ask < minDist) { Print("Buy stop terlalu dekat harga; sisi dilewati"); return false; }
      if(dir < 0 && bid - px < minDist) { Print("Sell stop terlalu dekat harga; sisi dilewati"); return false; }
      ok = (dir > 0) ? trade.BuyStop(lot, px, _Symbol, sl, 0.0, ORDER_TIME_GTC, 0, "MBO buy stop")
                     : trade.SellStop(lot, px, _Symbol, sl, 0.0, ORDER_TIME_GTC, 0, "MBO sell stop");
   }
   if(!ok)
      PrintFormat("Order gagal: retcode=%u (%s)", trade.ResultRetcode(), trade.ResultRetcodeDescription());
   return ok;
}

//+------------------------------------------------------------------+
void OnTick()
{
   CloseAtTime();                                  // cek tiap tick (murah)

   if(!IsNewBar()) return;                         // keputusan hanya di bar baru

   // batas rugi harian tercapai: batalkan order yang belum terisi
   if(HasPendingOrder() && DailyLossHit())
   {
      DeletePendingOrders();
      return;
   }

   datetime now = TimeCurrent();
   int off = OffsetFor(now);
   int bs = (InpRangeStartGmt + off) * 3600;
   int be = (InpRangeEndGmt   + off) * 3600;
   int ct = (InpEndGmt        + off) * 3600;
   int sod = SecondsOfDay(now);

   if(sod < be || sod >= ct)  return;              // hanya setelah kotak selesai, sebelum tutup
   if(g_doneDay == DayKey(now)) return;            // hari ini sudah diproses
   if(DailyLossHit())         return;

   // jangan menumpuk bila order/posisi hari ini sudah ada (mis. setelah restart EA)
   if(HasPendingOrder()) { g_doneDay = DayKey(now); return; }
   datetime dayStart = now - sod;
   if(HistorySelect(dayStart, now))
      for(int i = HistoryDealsTotal() - 1; i >= 0; i--)
      {
         ulong t = HistoryDealGetTicket(i);
         if(t == 0) continue;
         if(HistoryDealGetInteger(t, DEAL_MAGIC) == InpMagic &&
            HistoryDealGetString(t, DEAL_SYMBOL) == _Symbol &&
            HistoryDealGetInteger(t, DEAL_ENTRY) == DEAL_ENTRY_IN)
         { g_doneDay = DayKey(now); return; }
      }
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(PositionGetInteger(POSITION_MAGIC) == InpMagic &&
         PositionGetString(POSITION_SYMBOL) == _Symbol)
      { g_doneDay = DayKey(now); return; }
   }

   double hi = 0.0, lo = 0.0;
   if(!GetBox(dayStart, bs, be, hi, lo)) return;   // data kotak belum lengkap

   if(!SpreadOk())
   {
      Print("Spread terlalu besar; mencoba lagi di bar berikutnya");
      return;
   }

   g_doneDay = DayKey(now);                        // sejak sini hanya satu kali percobaan per hari
   if(InpTradeBuy)  PlaceSide(+1, hi, lo);
   if(InpTradeSell) PlaceSide(-1, hi, lo);
}
//+------------------------------------------------------------------+
