//+------------------------------------------------------------------+
//|                                             MatrixBreakout.mq5   |
//|  Indikator "Matrix Breakout" (rule video Trade By Data, mengacu  |
//|  pada artikel MQL5 "Matrix Breakout Pro"). Video memakai         |
//|  USDJPY M15; indikator bisa dipasang di simbol lain, tetapi      |
//|  hasil video hanya diklaim untuk USDJPY.                         |
//|                                                                  |
//|  ATURAN                                                          |
//|   1. Kotak = high & low 08.00-15.00 WIB (= 01:00-08:00 GMT).     |
//|   2. Pukul 15.00 WIB pasang BUY STOP di high dan SELL STOP di    |
//|      low. DUA-DUANYA BOLEH KENA (tidak saling membatalkan).      |
//|   3. SL di sisi seberang kotak (risiko dihitung dari jarak ini). |
//|   4. Tutup 03.00 WIB (= 20:00 GMT) bila belum kena SL.           |
//|   5. Musim panas AS & Eropa: jam TETAP SAMA (acuannya GMT),      |
//|      sehingga jam server broker bergeser 1 jam saat DST.         |
//|                                                                  |
//|  WAKTU: input memakai GMT (bawaan 1 / 8 / 20 = nilai bawaan      |
//|  artikel dengan GMT offset 0). Isi InpServerGmtWinter dengan     |
//|  selisih jam server broker terhadap GMT saat musim dingin        |
//|  (mis. 2 untuk broker GMT+2/+3). Bila InpBrokerUsDst=true,       |
//|  offset otomatis +1 saat DST AS (Mar minggu ke-2 s/d Nov minggu  |
//|  ke-1; pergantian dihitung per hari, selisih beberapa jam di     |
//|  hari pergantian diabaikan).                                     |
//|                                                                  |
//|  CATATAN: bila satu candle menyentuh kedua level, kedua sisi     |
//|  dianggap masuk di candle itu dan SL baru diperiksa mulai candle |
//|  berikutnya. Sinyal ditandai pada candle yang SUDAH TUTUP (tidak |
//|  repaint). Entry nyata = harga level (atau open bila gap).       |
//|  Bukan jaminan profit.                                           |
//+------------------------------------------------------------------+
#property copyright "Trade By Data - rule dari video"
#property version   "1.00"
#property indicator_chart_window
#property indicator_buffers 2
#property indicator_plots   2

#property indicator_label1  "Entry BUY"
#property indicator_type1   DRAW_ARROW
#property indicator_color1  clrDodgerBlue
#property indicator_width1  2

#property indicator_label2  "Entry SELL"
#property indicator_type2   DRAW_ARROW
#property indicator_color2  clrTomato
#property indicator_width2  2

//--- input (jam = GMT)
input int    InpRangeStartGmt   = 1;       // Kotak mulai (jam GMT)  = 08.00 WIB
input int    InpRangeEndGmt     = 8;       // Kotak selesai (jam GMT) = 15.00 WIB
input int    InpEndGmt          = 20;      // Tutup posisi (jam GMT)  = 03.00 WIB
input int    InpServerGmtWinter = 2;       // Selisih jam server vs GMT saat musim dingin
input bool   InpBrokerUsDst     = true;    // Server broker +1 jam saat DST AS
input int    InpDays            = 30;      // Jumlah hari yang ditampilkan
input int    InpArrowOffsetPts  = 30;      // Jarak panah dari candle (poin)
input color  InpBoxColor        = C'70,60,20'; // Warna kotak
input bool   InpShowStats       = true;    // Ringkasan di pojok chart
input bool   InpAlert           = true;    // Alert saat entry
input bool   InpPush            = false;   // Notifikasi push

#define PFX "MBO_"

double BufBuy[];
double BufSell[];

int      g_lastTotal = 0;
datetime g_lastAlertBar = 0;

struct SideState
  {
   bool     triggered;   // sudah masuk
   bool     open;        // masih berjalan
   int      idx;         // indeks bar masuk
   double   entry, exitPx;
   datetime tEntry, tExit;
   string   result;
   double   r;
  };

struct DayState
  {
   long     day;
   double   hi, lo;
   bool     haveBox;
   int      bs, be, ct;     // detik server hari ini
   SideState b, s;         // b = BUY, s = SELL
  };

//+------------------------------------------------------------------+
// DST AS: Minggu ke-2 Maret s/d Minggu ke-1 November (per hari)
bool UsDst(datetime t)
  {
   MqlDateTime d;
   TimeToStruct(t,d);
   datetime mar1=StringToTime(StringFormat("%04d.03.01",d.year));
   TimeToStruct(mar1,d);
   int firstSun=1+((7-d.day_of_week)%7);
   datetime start=mar1+(datetime)((firstSun+7-1)*86400);   // Minggu ke-2
   TimeToStruct(t,d);
   datetime nov1=StringToTime(StringFormat("%04d.11.01",d.year));
   MqlDateTime n;
   TimeToStruct(nov1,n);
   int sunNov=1+((7-n.day_of_week)%7);
   datetime end=nov1+(datetime)((sunNov-1)*86400);          // Minggu ke-1
   return (t>=start && t<end);
  }

int OffsetFor(long day)
  {
   int off=InpServerGmtWinter;
   if(InpBrokerUsDst && UsDst((datetime)(day*86400))) off++;
   return off;
  }

//+------------------------------------------------------------------+
int OnInit()
  {
   if(Period()!=PERIOD_M15)
      Print("PERINGATAN: indikator ini dirancang untuk grafik M15 (sesuai video).");

   int maxOff=InpServerGmtWinter+(InpBrokerUsDst?1:0);
   int minOff=InpServerGmtWinter;
   if(InpRangeEndGmt<=InpRangeStartGmt || InpEndGmt<=InpRangeEndGmt ||
      (InpRangeStartGmt+minOff)<0 || (InpEndGmt+maxOff)>24)
     {
      Print("Jam tidak valid: harus mulai < selesai < tutup (GMT) dan hasil konversi server tetap dalam 00:00-24:00.");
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

   IndicatorSetString(INDICATOR_SHORTNAME,"Matrix Breakout");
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

void FlushDay(DayState &d,datetime lastBarTime)
  {
   if(d.day<0 || !d.haveBox) return;
   string id=IntegerToString(d.day);
   datetime d0=(datetime)(d.day*86400);

   string nb=PFX+"BOX_"+id;
   if(ObjectFind(0,nb)<0) ObjectCreate(0,nb,OBJ_RECTANGLE,0,d0+d.bs,d.hi,d0+d.be,d.lo);
   ObjectSetInteger(0,nb,OBJPROP_TIME,0,d0+d.bs);
   ObjectSetDouble(0,nb,OBJPROP_PRICE,0,d.hi);
   ObjectSetInteger(0,nb,OBJPROP_TIME,1,d0+d.be);
   ObjectSetDouble(0,nb,OBJPROP_PRICE,1,d.lo);
   ObjectSetInteger(0,nb,OBJPROP_COLOR,InpBoxColor);
   ObjectSetInteger(0,nb,OBJPROP_FILL,true);
   ObjectSetInteger(0,nb,OBJPROP_BACK,true);
   ObjectSetInteger(0,nb,OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,nb,OBJPROP_HIDDEN,true);

   datetime tEnd=d0+d.ct;
   PutLine(PFX+"BS_"+id,d0+d.be,tEnd,d.hi,clrDodgerBlue,STYLE_DASH);
   PutText(PFX+"BST_"+id,d0+d.be,d.hi,"BUY STOP",clrDodgerBlue);
   PutLine(PFX+"SS_"+id,d0+d.be,tEnd,d.lo,clrTomato,STYLE_DASH);
   PutText(PFX+"SST_"+id,d0+d.be,d.lo,"SELL STOP",clrTomato);

   if(d.b.triggered)
     {
      string t=(d.b.result=="Berjalan")?"BUY Berjalan":StringFormat("BUY %s %+.2fR",d.b.result,d.b.r);
      color c=(d.b.result=="Berjalan")?clrSilver:(d.b.r>0?clrLimeGreen:clrTomato);
      PutText(PFX+"BX_"+id,(d.b.result=="Berjalan")?lastBarTime:d.b.tExit,d.b.exitPx,t,c);
     }
   if(d.s.triggered)
     {
      string t=(d.s.result=="Berjalan")?"SELL Berjalan":StringFormat("SELL %s %+.2fR",d.s.result,d.s.r);
      color c=(d.s.result=="Berjalan")?clrSilver:(d.s.r>0?clrLimeGreen:clrTomato);
      PutText(PFX+"SX_"+id,(d.s.result=="Berjalan")?lastBarTime:d.s.tExit,d.s.exitPx,t,c);
     }
  }

void ResetSide(SideState &x)
  {
   x.triggered=false; x.open=false; x.idx=-1;
   x.entry=0; x.exitPx=0; x.tEntry=0; x.tExit=0; x.result=""; x.r=0;
  }

void ResetDay(DayState &d,long day)
  {
   d.day=day; d.hi=-DBL_MAX; d.lo=DBL_MAX; d.haveBox=false;
   int off=(day>=0)?OffsetFor(day):InpServerGmtWinter;
   d.bs=(InpRangeStartGmt+off)*3600;
   d.be=(InpRangeEndGmt+off)*3600;
   d.ct=(InpEndGmt+off)*3600;
   ResetSide(d.b);
   ResetSide(d.s);
  }

// tutup sisi: hitung hasil dalam R (risiko = lebar kotak)
void CloseSide(SideState &x,int dir,double range,double px,datetime t,const string res,
               int &wins,int &losses,double &sumR)
  {
   x.open=false; x.exitPx=px; x.tExit=t;
   x.r=(range>0.0) ? (dir>0 ? px-x.entry : x.entry-px)/range : 0.0;
   x.result=res;
   sumR+=x.r;
   if(x.r>0) wins++; else losses++;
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

   // hitung ulang hanya saat ada bar baru (sinyal dari bar tertutup -> tidak repaint)
   if(prev_calculated>0 && rates_total==g_lastTotal) return(rates_total);
   g_lastTotal=rates_total;

   long lastDay=(long)(time[rates_total-1]/86400);
   long firstDay=lastDay-(InpDays-1);
   int startIdx=rates_total-1;
   while(startIdx>0 && (long)(time[startIdx-1]/86400)>=firstDay) startIdx--;

   int from=(prev_calculated==0) ? 0 : startIdx;
   for(int k=from;k<rates_total;k++) { BufBuy[k]=EMPTY_VALUE; BufSell[k]=EMPTY_VALUE; }
   ObjectsDeleteAll(0,PFX);

   double off=InpArrowOffsetPts*_Point;
   int wins=0,losses=0,nBuy=0,nSell=0;
   double sumR=0.0;
   int lastSignalBar=-1;
   string lastDir="";
   double lastEntry=0,lastSl=0;

   DayState d;
   ResetDay(d,-1);

   for(int i=startIdx;i<rates_total-1;i++)
     {
      long day=(long)(time[i]/86400);
      int  sod=(int)(time[i]%86400);

      if(day!=d.day)
        {
         double range=d.hi-d.lo;
         if(d.b.open && i>0) CloseSide(d.b,+1,range,close[i-1],time[i-1],"Waktu",wins,losses,sumR);
         if(d.s.open && i>0) CloseSide(d.s,-1,range,close[i-1],time[i-1],"Waktu",wins,losses,sumR);
         FlushDay(d,(i>0)?time[i-1]:time[i]);
         ResetDay(d,day);
        }

      //--- bentuk kotak
      if(sod>=d.bs && sod<d.be)
        {
         if(high[i]>d.hi) d.hi=high[i];
         if(low[i]<d.lo)  d.lo=low[i];
         d.haveBox=true;
         continue;
        }
      if(!d.haveBox || sod<d.be) continue;

      double range=d.hi-d.lo;

      //--- batas waktu tutup
      if(sod>=d.ct)
        {
         if(d.b.open) CloseSide(d.b,+1,range,open[i],time[i],"Waktu",wins,losses,sumR);
         if(d.s.open) CloseSide(d.s,-1,range,open[i],time[i],"Waktu",wins,losses,sumR);
         continue;
        }

      //--- kelola posisi yang berjalan (SL di sisi seberang kotak)
      if(d.b.open && i>d.b.idx && low[i]<=d.lo)
         CloseSide(d.b,+1,range,MathMin(open[i],d.lo),time[i],"SL",wins,losses,sumR);
      if(d.s.open && i>d.s.idx && high[i]>=d.hi)
         CloseSide(d.s,-1,range,MathMax(open[i],d.hi),time[i],"SL",wins,losses,sumR);

      //--- sentuhan level stop (masing-masing sisi maksimal 1x per hari)
      if(!d.b.triggered && high[i]>=d.hi)
        {
         d.b.triggered=true; d.b.open=true; d.b.idx=i; d.b.tEntry=time[i];
         d.b.entry=MathMax(open[i],d.hi); d.b.exitPx=d.b.entry; d.b.result="Berjalan";
         BufBuy[i]=low[i]-off; nBuy++;
         lastSignalBar=i; lastDir="BUY"; lastEntry=d.b.entry; lastSl=d.lo;
        }
      if(!d.s.triggered && low[i]<=d.lo)
        {
         d.s.triggered=true; d.s.open=true; d.s.idx=i; d.s.tEntry=time[i];
         d.s.entry=MathMin(open[i],d.lo); d.s.exitPx=d.s.entry; d.s.result="Berjalan";
         BufSell[i]=high[i]+off; nSell++;
         lastSignalBar=i; lastDir="SELL"; lastEntry=d.s.entry; lastSl=d.hi;
        }
     }

   FlushDay(d,time[rates_total-1]);

   //--- alert: sekali per bar, hanya sinyal di bar tertutup terakhir
   if(lastSignalBar==rates_total-2 && time[lastSignalBar]!=g_lastAlertBar && prev_calculated>0)
     {
      g_lastAlertBar=time[lastSignalBar];
      string msg=StringFormat("%s %s Matrix Breakout. Entry~%s SL %s",_Symbol,lastDir,
                              DoubleToString(lastEntry,_Digits),DoubleToString(lastSl,_Digits));
      if(InpAlert) Alert(msg);
      if(InpPush)  SendNotification(msg);
     }

   if(InpShowStats)
      Comment(StringFormat("Matrix Breakout (%d hari terakhir)\nEntry BUY: %d | SELL: %d\n"
                           "Menang: %d | Kalah: %d | Total: %+.2fR (selesai saja)\n"
                           "Ringkasan tampilan saja, BUKAN backtest (tanpa spread/slippage).",
                           InpDays,nBuy,nSell,wins,losses,sumR));
   return(rates_total);
  }
//+------------------------------------------------------------------+
