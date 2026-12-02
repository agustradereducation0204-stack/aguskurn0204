//+------------------------------------------------------------------+
//|                                          GoldLondonBreakout.mq5  |
//|  Indikator "Breakout London" XAUUSD, chart M30 (rule video       |
//|  Trade By Data, terinspirasi artikel breakout sesi London).      |
//|                                                                  |
//|  ATURAN                                                          |
//|   1. Pasang SMA 50 di chart M30.                                 |
//|   2. Kotak = high & low 11.00-15.00 WIB.                         |
//|   3. Setelah kotak selesai: harga di ATAS SMA 50 -> pasang       |
//|      BUY STOP di high kotak; harga di BAWAH SMA 50 -> SELL STOP  |
//|      di low kotak. Satu kena, yang lain batal (1 trade/hari).    |
//|   4. SL di sisi seberang kotak (risiko dihitung dari jarak ini). |
//|   5. Trailing stop: low terendah 3 candle terakhir (BUY) atau    |
//|      high tertinggi 3 candle terakhir (SELL); hanya bergerak     |
//|      searah profit.                                              |
//|   6. Tutup sebelum 05.00 WIB (musim panas AS: 04.00 WIB).        |
//|                                                                  |
//|  WAKTU: input = WAKTU SERVER BROKER. Bawaan kotak 06:00-10:00    |
//|  dan tutup 24:00 server = 11.00-15.00 / 05.00 WIB (musim dingin) |
//|  dan 10.00-14.00 / 04.00 WIB (musim panas AS) untuk broker       |
//|  GMT+2/GMT+3 yang mengikuti DST AS. Broker lain: ubah jam input. |
//|                                                                  |
//|  CATATAN: video tidak menjelaskan persis bagaimana filter SMA    |
//|  dipakai. Di sini: posisi close candle kotak terakhir terhadap   |
//|  SMA 50 menentukan sisi (BUY atau SELL). Matikan filter lewat    |
//|  InpUseSmaFilter=false untuk melihat kedua sisi.                 |
//|  Sinyal ditandai pada candle yang menyentuh level stop dan       |
//|  SUDAH TUTUP (tidak repaint). Entry nyata = harga level stop     |
//|  (atau open bila gap). Jika SL dan trailing kena dalam satu      |
//|  candle, dianggap kena stop.                                     |
//|  Bukan jaminan profit.                                           |
//+------------------------------------------------------------------+
#property copyright "Trade By Data - rule dari video"
#property version   "1.00"
#property indicator_chart_window
#property indicator_buffers 4
#property indicator_plots   4

#property indicator_label1  "SMA"
#property indicator_type1   DRAW_LINE
#property indicator_color1  clrGold
#property indicator_width1  1

#property indicator_label2  "Entry BUY"
#property indicator_type2   DRAW_ARROW
#property indicator_color2  clrDodgerBlue
#property indicator_width2  2

#property indicator_label3  "Entry SELL"
#property indicator_type3   DRAW_ARROW
#property indicator_color3  clrTomato
#property indicator_width3  2

#property indicator_label4  "Trailing stop"
#property indicator_type4   DRAW_LINE
#property indicator_color4  clrOrangeRed
#property indicator_width4  1

//--- input (jam = waktu server broker)
input int    InpSmaPeriod      = 50;      // Periode SMA
input bool   InpUseSmaFilter   = true;    // Filter SMA (di atas=BUY, di bawah=SELL)
input int    InpBoxStartHour   = 6;       // Kotak mulai: jam (server)
input int    InpBoxStartMin    = 0;       // Kotak mulai: menit
input int    InpBoxEndHour     = 10;      // Kotak selesai: jam (server)
input int    InpBoxEndMin      = 0;       // Kotak selesai: menit
input int    InpCloseHour      = 24;      // Tutup posisi: jam (server, 24 = akhir hari)
input int    InpCloseMin       = 0;       // Tutup posisi: menit
input int    InpTrailBars      = 3;       // Trailing: jumlah candle
input int    InpDays           = 30;      // Jumlah hari yang ditampilkan
input int    InpArrowOffsetPts = 100;     // Jarak panah dari candle (poin)
input color  InpBoxColor       = C'70,60,20';   // Warna kotak
input bool   InpShowStats      = true;    // Ringkasan di pojok chart
input bool   InpAlert          = true;    // Alert saat entry
input bool   InpPush           = false;   // Notifikasi push

#define PFX "GLB_"

double BufSma[];
double BufBuy[];
double BufSell[];
double BufTrail[];

int      g_lastTotal = 0;
datetime g_lastAlertBar = 0;
int      g_boxStart, g_boxEnd, g_closeT;

struct DayState
  {
   long     day;
   double   hi, lo;
   bool     haveBox;
   bool     sideDecided;
   bool     allowBuy, allowSell;
   double   boxLastClose, boxLastSma;
   bool     traded, inTrade;
   int      dir, entryIdx;
   double   entry, sl0, stop, exitPrice;
   datetime entryTime, exitTime;
   string   result;
   double   rMult;
  };

//+------------------------------------------------------------------+
int OnInit()
  {
   if(Period()!=PERIOD_M30)
      Print("PERINGATAN: indikator ini dirancang untuk grafik M30 (sesuai video).");
   if(InpSmaPeriod<2 || InpTrailBars<1)
     {
      Print("InpSmaPeriod harus >=2 dan InpTrailBars >=1.");
      return(INIT_PARAMETERS_INCORRECT);
     }
   g_boxStart=InpBoxStartHour*3600+InpBoxStartMin*60;
   g_boxEnd  =InpBoxEndHour*3600+InpBoxEndMin*60;
   g_closeT  =InpCloseHour*3600+InpCloseMin*60;
   if(g_boxEnd<=g_boxStart || g_closeT<=g_boxEnd || g_closeT>86400)
     {
      Print("Jam tidak valid: kotak mulai < kotak selesai < tutup <= 24:00.");
      return(INIT_PARAMETERS_INCORRECT);
     }

   SetIndexBuffer(0,BufSma,INDICATOR_DATA);
   SetIndexBuffer(1,BufBuy,INDICATOR_DATA);
   SetIndexBuffer(2,BufSell,INDICATOR_DATA);
   SetIndexBuffer(3,BufTrail,INDICATOR_DATA);
   PlotIndexSetInteger(1,PLOT_ARROW,233);
   PlotIndexSetInteger(2,PLOT_ARROW,234);
   for(int p=0;p<4;p++)
      PlotIndexSetDouble(p,PLOT_EMPTY_VALUE,EMPTY_VALUE);
   PlotIndexSetInteger(0,PLOT_DRAW_BEGIN,InpSmaPeriod-1);
   ArraySetAsSeries(BufSma,false);
   ArraySetAsSeries(BufBuy,false);
   ArraySetAsSeries(BufSell,false);
   ArraySetAsSeries(BufTrail,false);

   IndicatorSetString(INDICATOR_SHORTNAME,"Gold London Breakout");
   return(INIT_SUCCEEDED);
  }

void OnDeinit(const int reason)
  {
   ObjectsDeleteAll(0,PFX);
   Comment("");
  }

//+------------------------------------------------------------------+
void PutLine(const string name,datetime t1,datetime t2,double p,color clr,ENUM_LINE_STYLE st)
  {
   if(ObjectFind(0,name)<0) ObjectCreate(0,name,OBJ_TREND,0,t1,p,t2,p);
   ObjectSetInteger(0,name,OBJPROP_TIME,0,t1);
   ObjectSetDouble(0,name,OBJPROP_PRICE,0,p);
   ObjectSetInteger(0,name,OBJPROP_TIME,1,t2);
   ObjectSetDouble(0,name,OBJPROP_PRICE,1,p);
   ObjectSetInteger(0,name,OBJPROP_COLOR,clr);
   ObjectSetInteger(0,name,OBJPROP_STYLE,st);
   ObjectSetInteger(0,name,OBJPROP_RAY_RIGHT,false);
   ObjectSetInteger(0,name,OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,name,OBJPROP_HIDDEN,true);
  }

void PutText(const string name,datetime t,double p,const string txt,color clr)
  {
   if(ObjectFind(0,name)<0) ObjectCreate(0,name,OBJ_TEXT,0,t,p);
   ObjectSetInteger(0,name,OBJPROP_TIME,0,t);
   ObjectSetDouble(0,name,OBJPROP_PRICE,0,p);
   ObjectSetString(0,name,OBJPROP_TEXT,txt);
   ObjectSetInteger(0,name,OBJPROP_COLOR,clr);
   ObjectSetInteger(0,name,OBJPROP_FONTSIZE,8);
   ObjectSetInteger(0,name,OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,name,OBJPROP_HIDDEN,true);
  }

void FlushDay(DayState &s,datetime lastBarTime)
  {
   if(s.day<0 || !s.haveBox) return;
   string id=IntegerToString(s.day);
   datetime d0=(datetime)(s.day*86400);
   datetime tEnd=d0+g_closeT;

   string nb=PFX+"BOX_"+id;
   if(ObjectFind(0,nb)<0) ObjectCreate(0,nb,OBJ_RECTANGLE,0,d0+g_boxStart,s.hi,d0+g_boxEnd,s.lo);
   ObjectSetInteger(0,nb,OBJPROP_TIME,0,d0+g_boxStart);
   ObjectSetDouble(0,nb,OBJPROP_PRICE,0,s.hi);
   ObjectSetInteger(0,nb,OBJPROP_TIME,1,d0+g_boxEnd);
   ObjectSetDouble(0,nb,OBJPROP_PRICE,1,s.lo);
   ObjectSetInteger(0,nb,OBJPROP_COLOR,InpBoxColor);
   ObjectSetInteger(0,nb,OBJPROP_FILL,true);
   ObjectSetInteger(0,nb,OBJPROP_BACK,true);
   ObjectSetInteger(0,nb,OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,nb,OBJPROP_HIDDEN,true);

   if(!s.sideDecided) return;
   datetime tLvl=s.traded ? (s.result=="Berjalan" ? lastBarTime : s.exitTime) : tEnd;

   if(s.allowBuy)
     {
      PutLine(PFX+"BS_"+id,d0+g_boxEnd,tLvl,s.hi,clrDodgerBlue,STYLE_DASH);
      PutText(PFX+"BST_"+id,d0+g_boxEnd,s.hi,"BUY STOP",clrDodgerBlue);
     }
   if(s.allowSell)
     {
      PutLine(PFX+"SS_"+id,d0+g_boxEnd,tLvl,s.lo,clrTomato,STYLE_DASH);
      PutText(PFX+"SST_"+id,d0+g_boxEnd,s.lo,"SELL STOP",clrTomato);
     }

   if(s.traded)
     {
      string txt=s.result;
      if(s.result!="Berjalan") txt=s.result+StringFormat(" %+.2fR",s.rMult);
      color c=(s.result=="Berjalan")?clrSilver:(s.rMult>0?clrLimeGreen:clrTomato);
      PutText(PFX+"TX_"+id,tLvl,(s.result=="Berjalan")?s.entry:s.exitPrice,txt,c);
     }
  }

void ResetDay(DayState &s,long day)
  {
   s.day=day; s.hi=-DBL_MAX; s.lo=DBL_MAX;
   s.haveBox=false; s.sideDecided=false; s.allowBuy=false; s.allowSell=false;
   s.boxLastClose=0; s.boxLastSma=EMPTY_VALUE;
   s.traded=false; s.inTrade=false; s.dir=0; s.entryIdx=-1;
   s.entry=0; s.sl0=0; s.stop=0; s.exitPrice=0;
   s.entryTime=0; s.exitTime=0; s.result=""; s.rMult=0;
  }

double RMult(const DayState &s,double exitPx)
  {
   double risk=MathAbs(s.entry-s.sl0);
   if(risk<=0.0) return 0.0;
   return (s.dir>0 ? exitPx-s.entry : s.entry-exitPx)/risk;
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
   if(rates_total<InpSmaPeriod+5) return(0);

   //--- SMA (incremental)
   int s0=(prev_calculated>0) ? prev_calculated-1 : 0;
   for(int i=s0;i<rates_total;i++)
     {
      if(i<InpSmaPeriod-1) { BufSma[i]=EMPTY_VALUE; continue; }
      double sum=0.0;
      for(int k=0;k<InpSmaPeriod;k++) sum+=close[i-k];
      BufSma[i]=sum/InpSmaPeriod;
     }

   //--- logika breakout: hitung ulang hanya saat ada bar baru
   if(prev_calculated>0 && rates_total==g_lastTotal) return(rates_total);
   g_lastTotal=rates_total;

   long lastDay=(long)(time[rates_total-1]/86400);
   long firstDay=lastDay-(InpDays-1);
   int startIdx=rates_total-1;
   while(startIdx>0 && (long)(time[startIdx-1]/86400)>=firstDay) startIdx--;

   int from=(prev_calculated==0) ? 0 : startIdx;
   for(int k=from;k<rates_total;k++)
     {
      BufBuy[k]=EMPTY_VALUE; BufSell[k]=EMPTY_VALUE; BufTrail[k]=EMPTY_VALUE;
     }
   ObjectsDeleteAll(0,PFX);

   double off=InpArrowOffsetPts*_Point;
   int wins=0,losses=0,timeouts=0;
   double sumR=0.0;
   int lastSignalBar=-1;
   double lastEntry=0,lastSl=0;

   DayState s;
   ResetDay(s,-1);

   for(int i=startIdx;i<rates_total-1;i++)
     {
      long d=(long)(time[i]/86400);
      int  sod=(int)(time[i]%86400);

      if(d!=s.day)
        {
         if(s.inTrade && i>0) // hari lama selesai: tutup di close bar terakhir
           {
            s.inTrade=false; s.result="Waktu";
            s.exitPrice=close[i-1]; s.exitTime=time[i-1];
            s.rMult=RMult(s,s.exitPrice); sumR+=s.rMult; timeouts++;
            if(s.rMult>0) wins++; else losses++;
           }
         FlushDay(s,(i>0)?time[i-1]:time[i]);
         ResetDay(s,d);
        }

      //--- bentuk kotak
      if(sod>=g_boxStart && sod<g_boxEnd)
        {
         if(high[i]>s.hi) s.hi=high[i];
         if(low[i]<s.lo)  s.lo=low[i];
         s.haveBox=true;
         s.boxLastClose=close[i];
         s.boxLastSma=BufSma[i];
         continue;
        }
      if(!s.haveBox || sod<g_boxEnd) continue;

      //--- tentukan sisi (sekali, setelah kotak selesai)
      if(!s.sideDecided)
        {
         s.sideDecided=true;
         if(!InpUseSmaFilter) { s.allowBuy=true; s.allowSell=true; }
         else if(s.boxLastSma!=EMPTY_VALUE)
           {
            s.allowBuy =(s.boxLastClose>s.boxLastSma);
            s.allowSell=(s.boxLastClose<s.boxLastSma);
           }
        }

      //--- batas waktu tutup (bila < 24:00)
      if(sod>=g_closeT)
        {
         if(s.inTrade)
           {
            s.inTrade=false; s.result="Waktu";
            s.exitPrice=open[i]; s.exitTime=time[i];
            s.rMult=RMult(s,s.exitPrice); sumR+=s.rMult; timeouts++;
            if(s.rMult>0) wins++; else losses++;
           }
         continue;
        }

      //--- kelola posisi: trailing stop
      if(s.inTrade && i>s.entryIdx)
        {
         BufTrail[i]=s.stop;
         bool hit=(s.dir>0) ? (low[i]<=s.stop) : (high[i]>=s.stop);
         if(hit)
           {
            s.inTrade=false;
            s.exitTime=time[i];
            s.exitPrice=(s.dir>0) ? MathMin(open[i],s.stop) : MathMax(open[i],s.stop);
            s.rMult=RMult(s,s.exitPrice); sumR+=s.rMult;
            if(s.rMult>0) { s.result="Trail"; wins++; }
            else          { s.result="SL";    losses++; }
           }
         else if(i>=InpTrailBars-1)
           {
            double t=(s.dir>0) ? DBL_MAX : -DBL_MAX;
            for(int k=0;k<InpTrailBars;k++)
              {
               if(s.dir>0) t=MathMin(t,low[i-k]);
               else        t=MathMax(t,high[i-k]);
              }
            if(s.dir>0 && t>s.stop) s.stop=t;
            if(s.dir<0 && t<s.stop) s.stop=t;
           }
         continue;
        }

      //--- cari sentuhan level stop (1 trade/hari)
      if(s.traded) continue;

      bool tBuy =s.allowBuy  && high[i]>=s.hi;
      bool tSell=s.allowSell && low[i]<=s.lo;
      if(!tBuy && !tSell) continue;
      if(tBuy && tSell)   // dua sisi di candle yang sama: ambil yang levelnya lebih dekat ke open
         { if(MathAbs(open[i]-s.hi)<=MathAbs(open[i]-s.lo)) tSell=false; else tBuy=false; }

      s.traded=true; s.inTrade=true; s.entryIdx=i; s.entryTime=time[i];
      s.exitTime=time[i];
      if(tBuy)
        {
         s.dir=+1; s.entry=MathMax(open[i],s.hi); s.sl0=s.lo; BufBuy[i]=low[i]-off;
        }
      else
        {
         s.dir=-1; s.entry=MathMin(open[i],s.lo); s.sl0=s.hi; BufSell[i]=high[i]+off;
        }
      s.stop=s.sl0;
      s.exitPrice=s.entry;
      s.result="Berjalan";
      lastSignalBar=i; lastEntry=s.entry; lastSl=s.sl0;

      // trailing mulai berlaku setelah candle masuk tertutup
      if(i>=InpTrailBars-1)
        {
         double t=(s.dir>0) ? DBL_MAX : -DBL_MAX;
         for(int k=0;k<InpTrailBars;k++)
           {
            if(s.dir>0) t=MathMin(t,low[i-k]);
            else        t=MathMax(t,high[i-k]);
           }
         if(s.dir>0 && t>s.stop && t<s.entry) s.stop=t;
         if(s.dir<0 && t<s.stop && t>s.entry) s.stop=t;
        }
     }

   if(s.inTrade) s.result="Berjalan";
   FlushDay(s,time[rates_total-1]);

   //--- alert: sekali per bar, hanya sinyal di bar tertutup terakhir
   if(lastSignalBar==rates_total-2 && time[lastSignalBar]!=g_lastAlertBar && prev_calculated>0)
     {
      g_lastAlertBar=time[lastSignalBar];
      string dir=(BufBuy[lastSignalBar]!=EMPTY_VALUE)?"BUY":"SELL";
      string msg=StringFormat("%s %s breakout London. Entry~%s SL awal %s (trailing %d candle)",
                              _Symbol,dir,DoubleToString(lastEntry,_Digits),
                              DoubleToString(lastSl,_Digits),InpTrailBars);
      if(InpAlert) Alert(msg);
      if(InpPush)  SendNotification(msg);
     }

   if(InpShowStats)
      Comment(StringFormat("Gold London Breakout (%d hari terakhir)\nMenang: %d | Kalah: %d | Total: %+.2fR\n"
                           "Ringkasan tampilan saja, BUKAN backtest (tanpa spread/slippage).",
                           InpDays,wins,losses,sumR));
   return(rates_total);
  }
//+------------------------------------------------------------------+
