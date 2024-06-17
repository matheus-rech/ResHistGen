/* Step 04: Build final residential histories */

options sysprintfont=("Courier New" 8) leftmargin=0.75in nocenter compress=no;

/* Specify study type, folder name, and data path here: */
%let studyType = Cohort;  /* Study type: cancer registry or cohort (CanReg|Cohort) */
%let folderName = DemoCohort;  /* Folder name - used in path and PDF report titles */
%let path=C:\Work\ResHist\&folderName.;

/* Program parameters */
%let usePrty=True; /* Use address priorities to build the final residential history (True|False)? */
%let durOutMin=1;  /* Output address minimum in days */
%let trimVital=True; /* Did we use &trimVital in step 03 (True|False)? */

libname RHISTLIB "&path.\SAS_Data";
ods pdf file="&path.\SAS_Reports\04_BuildResHistory.pdf";


/* Get a copy of the consolidated address dataset */
data Addrs_Consol;
    set RHISTLIB.Addrs_Consol;
run;
/* Get a copy of the original address dataset */
data Addrs_All;
    set RHISTLIB.Addrs_All;
run;
/* Get a copy of the persons dataset */
data Persons;
    set RHISTLIB.Persons;
run;


/* Generate the residential history - determine the processing order and adjust the dates */

/* Identify the current (most-recent) address */
proc sort data=Addrs_Consol;
    by PersID Consol_ToDate
    /* Additional sort key if usePrty=True */
    %if &usePrty. = %quote(True) %then %do;
    /* If tied by ToDate, sort by address priority (highest priority will be last) */
    AddrPrty
    %end;
    Consol_FromDate NumAddrs;
run;
data Hist_Working1;
    set Addrs_Consol;
    by PersID Consol_ToDate
    /* Additional by variable if usePrty=True */
    %if &usePrty. = %quote(True) %then %do;
    AddrPrty
    %end;
    Consol_FromDate NumAddrs;
    if last.PersID then Order = 1;
    drop AddrGrp TotInAddrs;
run;

/* Set the procesing order for the rest in descending order by From-date */
proc sort data=Hist_Working1;
    by PersID descending Consol_FromDate
    /* Additional sort key if usePrty=True */
    %if &usePrty. = %quote(True) %then %do;
    descending AddrPrty
    %end;
    descending NumAddrs descending Consol_Durdays;
run;
data Hist_Working2;
    retain prev_Order 1;
    set Hist_Working1;
    by PersID descending Consol_FromDate
    /* Additional by variable if usePrty=True */
    %if &usePrty. = %quote(True) %then %do;
    descending AddrPrty
    %end;
    descending NumAddrs descending Consol_Durdays;
    if Order = . then Order = prev_Order + 1;
    output;
    if last.PersID then prev_Order = 1;
    else if Order ^= 1 then prev_Order = Order;
    drop prev_Order;
run;

%if &usePrty. = %quote(True) %then %do;
/* Capture the ToDate and Order of the highest priority address (the first address after
    the sort step) and then modify FromDate of lower priority addresses that occur
    earlier in the processing order.  This will prevent the dates of the earlier addresses
    from overlapping with the highest priority address. */
proc sort data=Hist_Working2;
    by PersID descending AddrPrty Order;
run;
data Hist_Working3;
    length HighestPrty_ToDate HighestPrty_Order  8;
    format HighestPrty_ToDate DATE9.;
    retain HighestPrty_ToDate HighestPrty_Order .;
    set Hist_Working2;
    by PersID descending AddrPrty Order;
    if first.PersID then do;
        HighestPrty_ToDate = Consol_ToDate;
        HighestPrty_Order = Order;
        end;
    else if (Order = < HighestPrty_Order) and (Consol_FromDate < HighestPrty_ToDate) then do;
        Consol_FromDate = HighestPrty_ToDate;
        FromDateMod = 'Y';
        end;
    output;
    if last.PersID then do;
        HighestPrty_Order = .;
        end;
    drop HighestPrty_ToDate HighestPrty_Order; /* Keep for testing */
run;
%end;
%if &usePrty. ^= %quote(True) %then %do;
/* Hist_Working3 is just a copy of Hist_Working2 */
data Hist_Working3;
    set Hist_Working2;
run;
%end;

/* Set adjusted dates so there are no gaps or overlaps */
proc sort data=Hist_Working3;
    by PersID Order;
run;
data Hist_Working4;
    retain prev_FromDate .;
    set Hist_Working3;
    by PersID Order;
    format Adj_FromDate Adj_ToDate DATE9.;
    /* Set Adj_ToDate: use previous FromDate unless this is the first one */
    if prev_FromDate ^= . then
         Adj_ToDate = prev_FromDate;
    else Adj_ToDate = Consol_ToDate;
    /* Set Adj_FromDate: use this FromDate unless it is
        within &durOutMin. days of this (adjusted) ToDate */
    if (Adj_ToDate - Consol_FromDate) < &durOutMin. then
         Adj_FromDate = Adj_ToDate; /* Duration will be zero days */
    else Adj_FromDate = Consol_FromDate;
    /* Set Adj_Durdays: we will remove any addresses with zero days duration */
    Adj_Durdays = Adj_ToDate - Adj_FromDate;
    output;
    prev_FromDate = Adj_FromDate;
    if last.PersID then prev_FromDate=.;
    drop prev_FromDate;
run;

/* Remove any with zero days duration to create the final history */
proc sort data=Hist_Working4;
    by PersID Adj_FromDate;
run;
data ResHist (drop=Base_Durdays)
        WeededAddrsOut (keep=AddrID AddrSource Num: MaxActAddrs
            Consol_Durdays Base_Durdays Adj_Durdays TotOutAddrs);
    set Hist_Working4 nobs=nobsIn;
    by PersID;
    TotOutAddrs = nobsIn; /* For weeding stats */
    Base_Durdays = Adj_ToDate - Consol_FromDate;
    if Adj_Durdays <= 0 then output WeededAddrsOut;
    else output ResHist; /* Include in the residential history */
    label AddrSource = "Type of address source";
    label NumAddrs = "Number of original address records used for this history address";
    label NumLN = "Number of LexisNexis address records used for this history address";
    label NumEvnt = "Number of &studyType. event records used for this history address";
    %if &studyType. = %quote(CanReg) %then %do; /* Cancer patient data */
    label NumBase = "Number of diagnosis event records used for this history address";
    %end; /* Cancer patient data */
    %if &studyType. = %quote(Cohort) %then %do; /* Cohort participant data */
    label NumBase = "Number of baseline event records used for this history address";
    %end; /* Cohort participant data */
    label MaxActAddrs = "Maximum address records active at one time";
    label TotOutAddrs = "Number of output addresses before weeding";
    rename GrpID=AddrID
        GrpAddrRef=AddrRef;
run;

/* Add address details based on AddrRef to the residential history */
proc sort data=ResHist; by PersID AddrRef; run;
proc sort data=Addrs_All; by PersID AddrID; run;
data ResHist2;
    merge ResHist (in=inHist)
        Addrs_All (in=inAddrs rename=(AddrID=AddrRef)
            keep=PersID AddrID AddrStreet AddrCity AddrSt AddrZIP);
    by PersID AddrRef;
    if inHist;
    if not inAddrs then putlog '### Missing address details, AddrID: ' AddrID;
    drop TotOutAddrs;
    rename
        Adj_FromDate = FromDate
        Adj_ToDate = ToDate
        Adj_Durdays = DurDays
        Pref_GeoLevel = GeoLevel
        Pref_Lat = Lat
        Pref_Lon = Lon;
run;

/* Add base date (date of diagnosis or date of baseline) */
proc sort data=ResHist2; by PersID; run;
proc sort data=Persons; by PersID; run;
data ResHist3;
    merge ResHist2 (in=inHist)
        Persons (in=inPers keep=PersID DateBase);
    by PersID;
    if inHist;
    if not inPers then putlog '### Missing base date, PersID=' PersID;
run;

/* At this point, the FromDate is the same as the previous ToDate.  In this step,
    we modify the FromDate or ToDate by a day so they are not the same.
    We also set the final durations, and flag the address at the base date */
proc sort data=ResHist3; by PersID FromDate; run;
data ResHist4;
    retain AddToTheFromDate '';
    set ResHist3;
    by PersID;
    orig_FromDate = FromDate;
    orig_ToDate = ToDate;
    /* If the AddToTheFromDate flag is on from the previous record */
    if AddToTheFromDate = 'Y' then do;
        FromDate = FromDate + 1;
        AddToTheFromDate = '';
        end;
    /* For all but the last interval and when to ToDate is not the BaseDate,
        subtract one day from ToDate */
    if not last.PersID then do; /* Modify dates for all but the last interval */
        /* If the ToDate is not the DateBase, subtract one */
        if ToDate ^= DateBase then ToDate = ToDate - 1;
        /* Else set a flag to add one to the next FromDate */
        else AddToTheFromDate = 'Y';
        end;
    /* For all intervals, set final durations and flag the address at DateBase */
    DurDays = ToDate - FromDate + 1;
    DurYears = yrdif(FromDate,ToDate+1,'ACT/ACT');
    if (FromDate <= DateBase) and (DateBase <= ToDate) then ResOnDateBase = 'Y';
    if last.PersID then
        AddToTheFromDate = ''; /* Reset the AddToFromDate */
    format DurDays 7.0 DurYears 7.2;
    format orig_FromDate orig_ToDate DATE9.;
    label DurDays = "Days at this address";
    label DurYears = "Years at this address";
    label ResOnDateBase = "Residence on the base date";
    %if &studyType. = %quote(CanReg) %then %do; /* Cancer patient data */
    label ResOnDateBase = "Residence on the date of diagnosis";
    %end; /* Cancer patient data */
    %if &studyType. = %quote(Cohort) %then %do; /* Cohort participant data */
    label ResOnDateBase = "Residence on the baseline date";
    %end; /* Cohort participant data */
    drop AddToTheFromDate orig_FromDate orig_ToDate; /* Comment out for testing */
run;

/* Specify the order of the ResHist variables and keep just what we need */
proc sql;
    create table ResHist5 as
    select PersID, AddrID,
        FromDate, ToDate, DurDays, DurYears,
        AddrStreet, AddrCity, AddrSt, AddrZIP,
        Lat, Lon, GeoLevel, AddrSource,
        NumAddrs, MaxActAddrs, NumLN, NumEvnt, NumBase, ResOnDateBase
    from ResHist4;
/* run; */

/* Final sort */
proc sort data=ResHist5;
    by PersID FromDate;
run;

/* QC: check the validity of the generated history (no gaps or overlaps) */
proc sort data=ResHist5; by PersID FromDate; run;
proc sort data=Persons; by PersID; run;
data temp_QC;
    retain prev_ToDate .;
    merge ResHist5 (in=inHist)
        Persons (in=inPers keep=PersID BirthDate Status DeathDate DateBase);
    by PersID;
    if inHist;
    if not inPers then putlog "### Missing person info for PersID:" PersID;
    if (prev_ToDate ^= .) and (FromDate ^= prev_ToDate + 1) then do;
        putlog "### Warning FromDate not equal to previous ToDate plus one for PersID: " PersID;
        putlog "###     FromDate=" FromDate " prev_ToDate=" prev_ToDate;
        end;
    %if &trimVital. = %quote(True) %then %do;
    if FromDate < BirthDate then do;
        putlog "### Warning FromDate is before date of birth for PersID: " PersID;
        putlog "###     FromDate=" FromDate " BirthDate=" BirthDate;
        end;
    if (Status = 'Died') and (ToDate > DeathDate) then do;
        putlog "### Warning ToDate is after date of death for PersID: " PersID;
        putlog "###     ToDate=" ToDate " DeathDate=" DeathDate;
        end;
    %end; /* &trimVital. = %quote(True) */
    /* Checks for ResOnDateBase flag values */
    if (ResOnDateBase = 'Y') and ((DateBase < FromDate) or (DateBase > ToDate)) then do;
        putlog "### Warning ResOnDateBase flag is on but "
            "interval dates do not include DateBase for PersID: " PersID;
        putlog "###     FromDate=" FromDate " ToDate=" ToDate " DateBase=" DateBase;
        end;
    if (ResOnDateBase ^= 'Y') and ((DateBase >= FromDate) and (DateBase <= ToDate)) then do;
        putlog "### Warning ResOnDateBase flag is off but "
            "interval dates include DateBase for PersID: " PersID;
        putlog "###     FromDate=" FromDate " ToDate=" ToDate " DateBase=" DateBase;
        end;
    if last.PersID then prev_ToDate = .;
    else prev_ToDate = ToDate;
    format prev_ToDate DATE9.;
run;


/* Keep a copy of the final residential history dataset */
options compress=yes;
data RHISTLIB.ResHist (label="Step 04: Final residential history dataset");
    set ResHist5;
run;
/* Keep a copy of the WeededAddrsOut dataset for optional reporting Step 24 */
data RHISTLIB.WeededAddrsOut (label="Step 04: Addresses weeded after history generation");
    set WeededAddrsOut;
run;
options compress=no;


/* Generate PDF report */
title1 "04_BuildResHistory";

title2 "Program parameters";
data temp_Parameters;
    length Parameter $25 Value $100;
    Parameter="studyType"; Value="&studyType."; output;
    Parameter="folderName"; Value="&folderName."; output;
    Parameter="usePrty"; Value="&usePrty."; output;
    Parameter="durOutMin"; Value="&durOutMin."; output;
    Parameter="trimVital"; Value="&trimVital."; output;
run;
proc print data=temp_Parameters;
    id Parameter;
run;

/* Add variables for reporting */
data temp_ResHist;
    set RHISTLIB.ResHist;
    /* Add flags for the source addresses used */
    if NumLN > 0 then UsedLN = 'Y';
    if NumEvnt > 0 then UsedEvnt = 'Y';
    if NumBase > 0 then UsedBase = 'Y';
    /* Add variable to indicate when ResOnDateBase used a base addr */
    if ResOnDateBase = 'Y' then do;
        if NumBase > 0 then ResOnDateBase_UsedBase = 1;
        else ResOnDateBase_UsedBase = 0;
        end;
    else ResOnDateBase_UsedBase = .;
    label UsedLN = "One or more LN address records used";
    label UsedEvnt = "One or more &studyType. event address records used";
    %if &studyType. = %quote(CanReg) %then %do; /* Cancer patient data */
    label UsedBase = "One or more diagnosis address records used";
    label ResOnDateBase_UsedBase = "Residence on date of Dx is an address at Dx";
    %end; /* Cancer patient data */
    %if &studyType. = %quote(Cohort) %then %do; /* Cohort participant data */
    label UsedBase = "One or more baseline address records used";
    label ResOnDateBase_UsedBase = "Residence on date of baseline is the baseline address";
    %end; /* Cohort participant data */
run;

title2 "Final address histories by history address";
proc freq data=temp_ResHist;
    table AddrSource / missing;
    table UsedLN / missing;
    table UsedEvnt / missing;
    table AddrSource*UsedLN*UsedEvnt / list missing;
    table GeoLevel / missing;
run;
ods pdf STARTPAGE=NO;
proc freq data=temp_ResHist;
    table ResOnDateBase / missing;
    table ResOnDateBase*NumBase / nocol nopercent missing;
run;
proc means data=temp_ResHist maxdec=2;
    var DurDays DurYears NumAddrs MaxActAddrs NumLN NumEvnt NumBase;
run;
proc freq data=temp_ResHist;
    table NumAddrs / missing;
    table MaxActAddrs / missing;
    table NumLN / missing;
    table NumEvnt / missing;
    table NumBase / missing;
run;
ods pdf STARTPAGE=YES;
proc freq data=temp_ResHist order=freq;
    table AddrSt;
run;

title2 "Final address histories by person";
/* Get totals by person for address counts, DurYears, and ResOnDateBase_UsedBase */
proc means data=temp_ResHist NOPRINT SUM;
    class PersID;
    var NumAddrs NumLN NumEvnt NumBase DurYears ResOnDateBase_UsedBase;
    output out=tempsumm_PersID SUM= / AUTONAME AUTOLABEL;
run;
data tempsumm_PersID2;
    set tempsumm_PersID;
    if _TYPE_ = 0 then delete;
    if NumBase_Sum > 0 then UsedBase = 'Y'; else UsedBase = 'N';
    select (ResOnDateBase_UsedBase_Sum);
        when (1) ResOnDateBase_UsedBase = 'Y';
        when (0) ResOnDateBase_UsedBase = 'N';
        when (.) ResOnDateBase_UsedBase = ' ';
        otherwise ResOnDateBase_UsedBase = '?';
        end;
    label _FREQ_ = "Number of addresses in personal address history";
    label DurYears_Sum = "Total years covered by a personal address history";
    label NumAddrs_Sum = "Total address records used per person";
    label NumLN_Sum = "LexisNexis address records used per person";
    %if &studyType. = %quote(CanReg) %then %do; /* Cancer patient data */
    label NumBase_Sum = "Cancer addr at Dx records used per person";
    label UsedBase = "Addr history uses one or more cancer addr at Dx records";
    label ResOnDateBase_UsedBase = "Residence on date of Dx is an address at Dx";
    %end; /* Cancer patient data */
    %if &studyType. = %quote(Cohort) %then %do; /* Cohort participant data */
    label NumBase_Sum = "Cohort baseline addr records used per person";
    label UsedBase = "Addr history uses one or more cohort baseline addr records";
    label ResOnDateBase_UsedBase = "Residence on date of baseline is the baseline address";
    %end; /* Cohort participant data */
    drop _TYPE_;
    rename _FREQ_ = NumResAddrs;
run;
proc freq data=tempsumm_PersID2;
    table UsedBase / missing;
    table ResOnDateBase_UsedBase;
run;
ods pdf STARTPAGE=NO;
proc means data=tempsumm_PersID2 maxdec=2;
    var DurYears_Sum NumResAddrs NumAddrs_Sum NumLN_Sum NumEvnt_Sum NumBase_Sum;
run;
proc freq data=tempsumm_PersID2;
    table NumResAddrs / missing;
    table NumAddrs_Sum / missing;
    table NumLN_Sum / missing;
    table NumEvnt_Sum / missing;
    table NumBase_Sum / missing;
run;
ods pdf STARTPAGE=YES;

title2 "Final address histories by person - range of years";
/* Get min and max dates by person */
proc means data=temp_ResHist NOPRINT MIN MAX;
    class PersID;
    var FromDate ToDate;
    output out=tempminmax_PersID MIN= MAX= / AUTONAME AUTOLABEL;
run;
data tempminmax_PersID2;
    set tempminmax_PersID;
    if _TYPE_ = 0 then delete;
    FromDate_MinYear = year(FromDate_Min);
    ToDate_MaxYear = year(ToDate_Max);
    format FromDate_MinYear ToDate_MaxYear 4.0;
    drop _FREQ_ _TYPE_;
run;
proc freq data=tempminmax_PersID2;
    table FromDate_MinYear / missing out=tempyearfreqs_FromYear outcum;
run;
proc freq data=tempminmax_PersID2;
    table ToDate_MaxYear / missing out=tempyearfreqs_ToYear outcum;
run;
/* Prep year percentages for graphing */
data tempyearfreqs_FromYear2;
    set tempyearfreqs_FromYear;
    drop COUNT CUM_FREQ;
    rename FromDate_MinYear = Year
        PERCENT = FromMinYear_Pct
        CUM_PCT = FromMinYear_CumPct;
run;
data tempyearfreqs_ToYear2;
    set tempyearfreqs_ToYear;
    drop COUNT CUM_FREQ;
    rename ToDate_MaxYear = Year
        PERCENT = ToMaxYear_Pct
        CUM_PCT = ToMaxYear_CumPct;
run;
/* Combine the from and to years */
proc sort data=tempyearfreqs_FromYear2; by Year; run;
proc sort data=tempyearfreqs_ToYear2; by Year; run;
data tempyearfreqs_combined;
    merge tempyearfreqs_FromYear2 (in=inFrom)
        tempyearfreqs_ToYear2 (in=inTo);
    by year;
    /* Add missing values for graphing a coverage band */
    FromMinYear_CovBand = FromMinYear_CumPct;
    if FromMinYear_CovBand = . then FromMinYear_CovBand = 100;
    ToMaxYear_CovBand = ToMaxYear_CumPct;
    if ToMaxYear_CovBand = . then ToMaxYear_CovBand = 0;
    /* Put max year in a macro variable for the graph's x-axis controls */
    if last.year then call symputx("maxYear", Year);
run;
/* Graph of the range of years in the residential history results */
ods graphics on / width=7in; /* Make graph wider (default is 6in) */
proc sgplot data=tempyearfreqs_combined noborder;
    band x=Year lower=FromMinYear_CovBand upper=ToMaxYear_CovBand /
        name="CoverageBand"
        legendlabel="Residential history coverage" nooutline transparency=0.65;
    series x=Year y=FromMinYear_CumPct /
        name="FromLine"
        lineattrs=(pattern=solid color=green thickness=2pt)
        legendlabel="Cumulative percent of earliest From Year";
    series x=Year y=ToMaxYear_CumPct /
        name="ToLine"
        lineattrs=(pattern=solid color=blue thickness=2pt)
        legendlabel="Cumulative percent of latest To Year";
    xaxis label="Year in Residential History" values=(1950 to 2010 by 10 &maxYear.)
        /* labelattrs=(color=grey) valueattrs=(color=grey) */ ;
    yaxis label="Percent" values=(0 to 100 by 20) labelpos=top
        /* labelattrs=(color=grey) valueattrs=(color=grey) */;
    keylegend "FromLine" "ToLine" / location=inside position=topleft across=1 noborder;
run;


ods pdf close;
