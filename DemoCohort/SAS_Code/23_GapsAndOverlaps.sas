/* 23_GapsAndOverlaps - Optional step to generate statistics on gaps and overlaps
    in the address sequence. Assumes 03_ConsolidateAddrs has been run. */

options sysprintfont=("Courier New" 8) leftmargin=0.75in nocenter compress=no;

/* Specify study type, folder name, and data path here: */
%let studyType = Cohort;  /* Study type: cancer registry or cohort (CanReg|Cohort) */
%let folderName = DemoCohort;  /* Folder name - used in path and PDF report titles */
%let path=C:\Work\ResHist\&folderName.;

libname RHISTLIB "&path.\SAS_Data";
ods pdf file="&path.\SAS_Reports\23_GapsAndOverlaps.pdf";


/* Get a copy of the Addrs_Consol dataset */
data Addrs_Consol;
    set RHISTLIB.Addrs_Consol;
run;


/* Generate PDF report */
title1 "23_GapsAndOverlaps";

title2 "Program parameters";
data temp_Parameters;
    length Parameter $25 Value $100;
    Parameter="studyType"; Value="&studyType."; output;
    Parameter="folderName"; Value="&folderName."; output;
run;
proc print data=temp_Parameters;
    id Parameter;
run;

title2 "Summary of gaps and overlaps in final merged addresses";
/* For gap and overlap statistics, create an interval dataset from the final merged addresses */
/* For each address, write a pair of event records */
data final_AddrEvents;
    length PersID $8 GrpID $14 EventDate 8 EventType $5;
    set Addrs_Consol;
    if Consol_Durdays > 1; /* Make sure ToDate is after FromDate */
    EventDate = Consol_FromDate;
    EventType = 'Start';
    output;
    EventDate = Consol_ToDate;
    EventType = 'End';
    output;
    format EventDate DATE9.;
    keep PersID GrpID EventDate EventType Pref_Lat Pref_Lon;
    rename
        Pref_Lat = Lat
        Pref_Lon = Lon;
run;
/* For each PersID, create a set of time interval records from the event records,
    keeping track of how many addresses are active in each interval */
proc sort data=final_AddrEvents; by PersID EventDate EventType GrpID; run;
data final_AddrIntervals;
    length PersID $8 IntvNum IntvFrom IntvTo AddrCount 8;
    retain IntvFrom . IntvNum AddrCount 0
        prev_Lat prev_Lon PairDist_km .;
    set final_AddrEvents;
    by PersID EventDate;
    if first.PersID then do;
        if EventType ^= 'Start' then
            putlog "### Warning, first event not a Start event, "
                PersID EventDate EventType GrpID;
        /* Start an interval record */
        IntvFrom = EventDate;
        AddrCount = AddrCount + 1;
        prev_Lat = Lat;
        prev_lon = Lon;
        end;
    else /* not first.PersID */ do;
        if first.EventDate then do; /* Write the previous interval record */
            IntvTo = EventDate;
            /* If interval ends with a Start event, subtract one day from IntvTo date */
            if EventType = 'Start' then IntvTo = IntvTo - 1;
            IntvNum = IntvNum + 1;
            IntvDurMos = intck('month',IntvFrom,IntvTo+1); /* Number of months in the interval */
            output;
            end; /* last.EventDate */
        if EventType = 'Start' then do;
            AddrCount = AddrCount + 1;
            if (Lat^=.) and (Lon^=.) and (prev_Lat^=.) and (prev_Lon^=.) then
                PairDist_km = geodist(Lat, Lon, prev_Lat, prev_Lon);
            prev_Lat = Lat;
            prev_Lon = Lon;
            end;
        if EventType = 'End' then do;
            AddrCount = AddrCount - 1;
            prev_Lat = .;
            Prev_Lon = .;
            PairDist_km = .;
            end;
        if last.EventDate then do;
            /* Start the next interval record */
            IntvFrom = EventDate;
            /* If interval starts with a End event, add one day to IntvFrom date */
            if EventType = 'End' then IntvFrom = IntvFrom + 1;
            end; /* last.EventDate */
        end; /* not first.PersID */
    if last.PersID then do;
        if EventType ^= 'End' then
            putlog "### Warning, last event not an End event, "
                PersID EventDate EventType GrpID;
        if AddrCount ^= 0 then
            putlog "### Non-zero address count at end of group, "
                PersID EventDate EventType GrpID AddrCount;
        /* Prep for next group */
        IntvFrom = .;
        IntvNum = 0;
        AddrCount = 0;
        end;
    format IntvFrom IntvTo DATE9.;
    keep PersID IntvNum IntvFrom IntvTo AddrCount IntvDurMos PairDist_km
        /* Lat Lon Prev_Lat prev_Lon /* Keep for testing */
        ;
run;
/* Get total IntvDurMos by AddrCount */
proc means data=final_AddrIntervals NOPRINT SUM;
    class AddrCount;
    var IntvDurMos;
    output out=final_GapsOverlaps SUM=AddrCountMos;
run;
data final_GapsOverlaps2;
    length AddrCountText $10;
    retain TotAddrMos .;
    set final_GapsOverlaps;
    if _TYPE_ = 0 then TotAddrMos = AddrCountMos;
    else if _TYPE_ = 1 then do;
        if AddrCount = 0 then AddrCountText = "0 (gap)";
        else AddrCountText = put(AddrCount,4.);
        AddrCountPct = AddrCountMos * 100 / TotAddrMos;
        output;
        end;
    format AddrCountPct 8.3;
    label AddrCountText = 'Number of_simultaneous_addresses';
    label _FREQ_ = 'Total_number of_intervals';
    label AddrCountMos = 'Total_person-months';
    label AddrCountPct = 'Percent_of total_person-months';
    drop _TYPE_ TotAddrMos;
    rename _FREQ_ = NumIntvls;
run;
title3 "Counts and precent of time by number of simultaneous addresses";
proc print data=Final_GapsOverlaps2 split='_';
    id AddrCountText;
    var NumIntvls AddrCountMos AddrCountPct;
run;
/* Get summary stats for PairDist_km by AddrCount */
proc means data=final_AddrIntervals NOPRINT NWAY N MIN MEAN MAX STD;
    class AddrCount;
    var PairDist_km;
    output out=final_AddrPairDist N= MIN= MEAN= MAX= STD= / AUTONAME AUTOLABEL;
run;
data final_AddrPairDist2;
    length AddrCountText $10;
    set final_AddrPairDist;
    if AddrCount = 0 then AddrCountText = "0 (gap)";
    else                  AddrCountText = put(AddrCount,4.);
    label AddrCountText = 'Number of_simultaneous_addresses';
    label _FREQ_ = 'Total_number of_intervals';
    label PairDist_km_N = 'Pairwise_distance_N';
    label PairDist_km_Min = 'Pairwise_distance_Min (km)';
    label PairDist_km_Mean = 'Pairwise_distance_Mean (km)';
    label PairDist_km_Max = 'Pairwise_distance_Max (km)';
    label PairDist_km_StdDev = 'Pairwise_distance_StdDev (km)';
    drop _TYPE_;
    rename _FREQ_ = NumIntvls;
run;
title3 "Distances between pairs of simultaneous addresses";
proc print data=final_AddrPairDist2 split='_';
    id AddrCountText;
    var NumIntvls PairDist_km:;
run;
/* Histogram: use PROC UNIVARIATE to create binned input to SGPLOT HBARPARM */
proc univariate data=final_AddrIntervals noprint;
    histogram PairDist_km / noplot outhist=outhist nendpoints=50;
run;
data outhist2;
    retain _CUMPCT_ 0;
    set outhist;
    _CUMPCT_ = _CUMPCT_ + _OBSPCT_;
    label _COUNT_ = "Obs count in interval";
    label _OBSPCT_ = "Percent of obs in interval";
    label _CUMPCT_ = "Cumulative percent of obs";
    format _OBSPCT_ _CUMPCT_ 5.2;
run;
ods graphics on / width=6.5in height=9in;
proc SGPLOT data=outhist2 noborder ;
    hbarparm category=_MINPT_ response=_OBSPCT_ / barwidth=.7 nooutline fillattrs=(color="#4D7EBF");
    yaxistable _COUNT_ _OBSPCT_ _CUMPCT_ _MINPT_ / position=left;
    yaxis display=none fitpolicy=none;
    xaxis labelattrs=(Size=8) valueattrs=(Size=8);
run;
quit;


ods pdf close;
