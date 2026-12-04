//+------------------------------------------------------------------+
//|                                                  MBG.mq5  |
//|  Momentum BreakOut Gold (MBG) - indikator XAUUSD, timeframe M5. |
//|  Aturan:                                                         |
//|   1. Kotak = high & low 06.00-11.00 WIB                          |
//|   2. Mulai 11.15 WIB: candle M5 PERTAMA yang CLOSE di luar kotak |
//|      -> close di atas = BUY, close di bawah = SELL               |
//|   3. SL di sisi seberang kotak, TP = RR 1:1                      |
//|   4. Tutup 03.00 WIB bila belum kena SL/TP                       |
//|   5. Maksimal 1 transaksi per hari                               |
//|  Musim panas AS (Mar-Nov): semua jam 1 jam lebih awal.           |
//|                                                                  |
//|  CATATAN WAKTU: input memakai WAKTU SERVER BROKER. Broker yang   |
//|  mengikuti DST AS (GMT+2 musim dingin / GMT+3 musim panas)       |
//|  otomatis cocok dengan nilai bawaan:                             |
//|   kotak 01:00-06:00, mulai 06:15, tutup 22:00 (server)           |
//|  = 06.00-11.00 / 11.15 / 03.00 WIB (dingin) dan                  |
//|    05.00-10.00 / 10.15 / 02.00 WIB (panas).                      |
//|  Broker lain: sesuaikan jam input. Jangan dipakai di grafik      |
//|  selain M5.                                                      |
//+------------------------------------------------------------------+
#property copyright "Momentum BreakOut Gold (MBG)"
#property version   "1.00"
#property indicator_chart_window
#property indicator_buffers 2
#property indicator_plots   2

#property indicator_label1  "Sinyal BUY"
#property indicator_type1   DRAW_ARROW
#property indicator_color1  clrDodgerBlue
#property indicator_width1  2

#property indicator_label2  "Sinyal SELL"
#property indicator_type2   DRAW_ARROW
#property indicator_color2  clrTomato
#property indicator_width2  2

//--- input (jam = waktu server broker)
input int    InpBoxStartHour   = 1;       // Kotak mulai: jam (server)
input int    InpBoxStartMin    = 0;       // Kotak mulai: menit
input int    InpBoxEndHour     = 6;       // Kotak selesai: jam (server)
input int    InpBoxEndMin      = 0;       // Kotak selesai: menit
input int    InpScanStartHour  = 6;       // Mulai cari breakout: jam (server)
input int    InpScanStartMin   = 15;      // Mulai cari breakout: menit
input int    InpCloseHour      = 22;      // Batas waktu tutup posisi: jam (server)
input int    InpCloseMin       = 0;       // Batas waktu tutup posisi: menit
input double InpRR             = 1.0;     // Risk:Reward (1.0 = RR 1:1)
input int    InpDays           = 30;      // Jumlah hari yang ditampilkan
input int    InpArrowOffsetPts = 50;      // Jarak panah dari candle (poin)
input color  InpBoxColor       = C'70,60,20'; // Warna kotak
input color  InpTPColor        = clrLimeGreen; // Warna TP
input color  InpSLColor        = clrTomato;    // Warna SL
input bool   InpShowStats      = true;    // Tampilkan ringkasan di pojok chart
input bool   InpAlert          = true;    // Alert saat ada sinyal baru
input bool   InpPush           = false;   // Kirim notifikasi push

#define PFX "MBG_"

double BufBuy[];
double BufSell[];

int      g_lastTotal = 0;
datetime g_lastAlertBar = 0;

int g_boxStart, g_boxEnd, g_scanStart, g_closeT;   // detik sejak 00:00 server

// status per hari (dipakai saat satu pass)
struct DayState
  {
   long     day;
   double   hi, lo;
   bool     haveBox;
   bool     traded;
   bool     inTrade;
   int      dir;         // +1 buy, -1 sell
   double   entry, sl, tp;
   datetime entryTime;
   datetime exitTime;
   double   exitPrice;
   string   result;      // "TP", "SL", "Waktu", "Berjalan"
  };

//+------------------------------------------------------------------+
int OnInit()
  {
   if(Period()!=PERIOD_M5)
      Print("PERINGATAN: indikator ini dirancang untuk grafik M5 (timeframe rancangan strategi).");

   g_boxStart  = InpBoxStartHour*3600  + InpBoxStartMin*60;
   g_boxEnd    = InpBoxEndHour*3600    + InpBoxEndMin*60;
   g_scanStart = InpScanStartHour*3600 + InpScanStartMin*60;
   g_closeT    = InpCloseHour*3600     + InpCloseMin*60;

   if(g_boxEnd<=g_boxStart || g_scanStart<g_boxEnd || g_closeT<=g_scanStart)
     {
      Print("Input jam tidak valid: harus kotak mulai < kotak selesai <= mulai cari < tutup.");
      return(INIT_PARAMETERS_INCORRECT);
     }

   SetIndexBuffer(0,BufBuy,INDICATOR_DATA);
   SetIndexBuffer(1,BufSell,INDICATOR_DATA);
   PlotIndexSetInteger(0,PLOT_ARROW,233);
   PlotIndexSetInteger(1,PLOT_ARROW,234);
   PlotIndexSetDouble(0,PLOT_EMPTY_VALUE,EMPTY_VALUE);
   PlotIndexSetDouble(1,PLOT_EMPTY_VALUE,EMPTY_VALUE);
   ArraySetAsSeries(BufBuy,false);
   ArraySetAsSeries(BufSell,false);

   IndicatorSetString(INDICATOR_SHORTNAME,"MBG - Momentum BreakOut Gold");
   return(INIT_SUCCEEDED);
  }

void OnDeinit(const int reason)
  {
   ObjectsDeleteAll(0,PFX);
   Comment("");
  }

//+------------------------------------------------------------------+
//| Gambar kotak + garis entry/SL/TP untuk satu hari                  |
//+------------------------------------------------------------------+
void DrawLine(const string name,datetime t1,datetime t2,double p1,double p2,color clr,ENUM_LINE_STYLE st)
  {
   if(ObjectFind(0,name)<0)
      ObjectCreate(0,name,OBJ_TREND,0,t1,p1,t2,p2);
   ObjectSetInteger(0,name,OBJPROP_TIME,0,t1);
   ObjectSetDouble(0,name,OBJPROP_PRICE,0,p1);
   ObjectSetInteger(0,name,OBJPROP_TIME,1,t2);
   ObjectSetDouble(0,name,OBJPROP_PRICE,1,p2);
   ObjectSetInteger(0,name,OBJPROP_COLOR,clr);
   ObjectSetInteger(0,name,OBJPROP_STYLE,st);
   ObjectSetInteger(0,name,OBJPROP_RAY_RIGHT,false);
   ObjectSetInteger(0,name,OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,name,OBJPROP_HIDDEN,true);
  }

void FlushDay(DayState &s,datetime lastBarTime)
  {
   if(s.day<0 || !s.haveBox) return;
   string id=IntegerToString(s.day);
   datetime d0=(datetime)(s.day*86400);

   // kotak
   string nb=PFX+"BOX_"+id;
   if(ObjectFind(0,nb)<0)
      ObjectCreate(0,nb,OBJ_RECTANGLE,0,d0+g_boxStart,s.hi,d0+g_closeT,s.lo);
   ObjectSetInteger(0,nb,OBJPROP_TIME,0,d0+g_boxStart);
   ObjectSetDouble(0,nb,OBJPROP_PRICE,0,s.hi);
   ObjectSetInteger(0,nb,OBJPROP_TIME,1,d0+g_closeT);
   ObjectSetDouble(0,nb,OBJPROP_PRICE,1,s.lo);
   ObjectSetInteger(0,nb,OBJPROP_COLOR,InpBoxColor);
   ObjectSetInteger(0,nb,OBJPROP_FILL,true);
   ObjectSetInteger(0,nb,OBJPROP_BACK,true);
   ObjectSetInteger(0,nb,OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,nb,OBJPROP_HIDDEN,true);

   if(!s.traded) return;

   datetime tEnd=(s.result=="Berjalan") ? lastBarTime : s.exitTime;
   DrawLine(PFX+"EN_"+id,s.entryTime,tEnd,s.entry,s.entry,clrSilver,STYLE_DOT);
   DrawLine(PFX+"SL_"+id,s.entryTime,tEnd,s.sl,s.sl,InpSLColor,STYLE_SOLID);
   DrawLine(PFX+"TP_"+id,s.entryTime,tEnd,s.tp,s.tp,InpTPColor,STYLE_SOLID);

   string nt=PFX+"TX_"+id;
   if(ObjectFind(0,nt)<0)
      ObjectCreate(0,nt,OBJ_TEXT,0,tEnd,s.exitPrice);
   ObjectSetInteger(0,nt,OBJPROP_TIME,0,tEnd);
   ObjectSetDouble(0,nt,OBJPROP_PRICE,0,(s.result=="Berjalan") ? s.entry : s.exitPrice);
   ObjectSetString(0,nt,OBJPROP_TEXT,s.result);
   ObjectSetInteger(0,nt,OBJPROP_COLOR,(s.result=="TP")?InpTPColor:(s.result=="SL")?InpSLColor:clrSilver);
   ObjectSetInteger(0,nt,OBJPROP_FONTSIZE,8);
   ObjectSetInteger(0,nt,OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,nt,OBJPROP_HIDDEN,true);
  }

void ResetDay(DayState &s,long day)
  {
   s.day=day; s.hi=-DBL_MAX; s.lo=DBL_MAX;
   s.haveBox=false; s.traded=false; s.inTrade=false;
   s.dir=0; s.entry=0; s.sl=0; s.tp=0;
   s.entryTime=0; s.exitTime=0; s.exitPrice=0; s.result="";
  }

//+------------------------------------------------------------------+
int OnCalculate(const int rates_total,
                const int prev_calculated,
                const datetime &time[],
                const double &open[],
                const double &high[],
                const double &low[],
                const double &close[],
                const long &tick_volume[],
                const long &volume[],
                const int &spread[])
  {
   if(rates_total<10) return(0);

   // Hitung ulang hanya saat ada bar baru (atau pertama kali).
   // Sinyal hanya dari bar yang SUDAH TUTUP -> tidak repaint.
   if(prev_calculated>0 && rates_total==g_lastTotal)
      return(rates_total);
   g_lastTotal=rates_total;

   // indeks awal = hari pertama dari InpDays hari terakhir
   long lastDay=(long)(time[rates_total-1]/86400);
   long firstDay=lastDay-(InpDays-1);
   int startIdx=rates_total-1;
   while(startIdx>0 && (long)(time[startIdx-1]/86400)>=firstDay) startIdx--;

   // bersihkan buffer pada rentang yang dihitung ulang
   for(int k=startIdx;k<rates_total;k++)
     {
      BufBuy[k]=EMPTY_VALUE;
      BufSell[k]=EMPTY_VALUE;
     }
   if(startIdx>0 && prev_calculated==0)
      for(int k=0;k<startIdx;k++){ BufBuy[k]=EMPTY_VALUE; BufSell[k]=EMPTY_VALUE; }

   // hapus objek lama lalu gambar ulang (jumlah kecil)
   ObjectsDeleteAll(0,PFX);

   double off=InpArrowOffsetPts*_Point;
   int wins=0,losses=0,timeouts=0;
   int lastSignalBar=-1;

   DayState s;
   ResetDay(s,-1);

   // i < rates_total-1  -> bar yang masih berjalan tidak ikut dihitung
   for(int i=startIdx;i<rates_total-1;i++)
     {
      long d=(long)(time[i]/86400);
      int  sod=(int)(time[i]%86400);

      if(d!=s.day)
        {
         if(s.inTrade) // hari lama selesai tanpa SL/TP: tutup di bar terakhir hari itu
           {
            s.result="Waktu"; s.inTrade=false;
            timeouts++;
           }
         FlushDay(s,(i>0)?time[i-1]:time[i]);
         ResetDay(s,d);
        }

      // 1) bentuk kotak
      if(sod>=g_boxStart && sod<g_boxEnd)
        {
         if(high[i]>s.hi) s.hi=high[i];
         if(low[i]<s.lo)  s.lo=low[i];
         s.haveBox=true;
         continue;
        }

      if(!s.haveBox) continue;

      // 2) batas waktu: tutup posisi yang masih terbuka
      if(sod>=g_closeT)
        {
         if(s.inTrade)
           {
            s.inTrade=false; s.result="Waktu";
            s.exitTime=time[i]; s.exitPrice=open[i];
            timeouts++;
           }
         continue;
        }

      if(sod<g_scanStart) continue;

      // 3) kelola posisi yang sedang berjalan (cek SL/TP pada bar ini)
      if(s.inTrade)
        {
         bool hitSL=(s.dir>0) ? (low[i]<=s.sl)  : (high[i]>=s.sl);
         bool hitTP=(s.dir>0) ? (high[i]>=s.tp) : (low[i]<=s.tp);
         if(hitSL) // jika SL dan TP kena di bar yang sama, anggap SL (konservatif)
           {
            s.inTrade=false; s.result="SL"; s.exitTime=time[i]; s.exitPrice=s.sl; losses++;
           }
         else if(hitTP)
           {
            s.inTrade=false; s.result="TP"; s.exitTime=time[i]; s.exitPrice=s.tp; wins++;
           }
         continue;
        }

      // 4) cari candle pertama yang close di luar kotak (1 transaksi/hari)
      if(s.traded) continue;

      if(close[i]>s.hi || close[i]<s.lo)
        {
         s.traded=true; s.inTrade=true;
         s.entryTime=time[i];
         s.entry=close[i];
         if(close[i]>s.hi) { s.dir=+1; s.sl=s.lo; BufBuy[i]=low[i]-off; }
         else              { s.dir=-1; s.sl=s.hi; BufSell[i]=high[i]+off; }
         double risk=MathAbs(s.entry-s.sl);
         s.tp=(s.dir>0) ? s.entry+risk*InpRR : s.entry-risk*InpRR;
         s.result="Berjalan";
         s.exitTime=time[i];
         s.exitPrice=s.entry;
         lastSignalBar=i;
        }
     }

   // hari terakhir yang masih berjalan
   if(s.inTrade) s.result="Berjalan";
   FlushDay(s,time[rates_total-1]);

   // alert: hanya sekali per bar sinyal, hanya bila sinyal ada di bar tertutup terakhir
   if(lastSignalBar==rates_total-2 && time[lastSignalBar]!=g_lastAlertBar && prev_calculated>0)
     {
      g_lastAlertBar=time[lastSignalBar];
      string dir=(BufBuy[lastSignalBar]!=EMPTY_VALUE)?"BUY":"SELL";
      string msg=StringFormat("%s %s breakout kotak. Entry~%s SL %s TP %s",
                              _Symbol,dir,
                              DoubleToString(s.entry,_Digits),
                              DoubleToString(s.sl,_Digits),
                              DoubleToString(s.tp,_Digits));
      if(InpAlert) Alert(msg);
      if(InpPush)  SendNotification(msg);
     }

   if(InpShowStats)
      Comment(StringFormat("MBG - Momentum BreakOut Gold (%d hari terakhir)\nTP: %d | SL: %d | Tutup waktu: %d\n"
                           "Ringkasan tampilan saja, BUKAN hasil backtest (tanpa spread/slippage).",
                           InpDays,wins,losses,timeouts));

   return(rates_total);
  }
//+------------------------------------------------------------------+
