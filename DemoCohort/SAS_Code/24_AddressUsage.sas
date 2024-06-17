/* 24_AddressUsage - Optional step to generate statistics on the usage of
    original address records in the generated residential histories.
    Assumes 03_ConsolidateAddrs and 04_BuildResHistory have been run. */

options sysprintfont=("Courier New" 8) leftmargin=0.75in nocenter compress=no;

/* Specify study type, folder name, and data path here: */
%let studyType = Cohort;  /* Study type: cancer registry or cohort (CanReg|Cohort) */
%let folderName = DemoCohort;  /* Folder name - used in path and PDF report titles */
%let path=C:\Work\ResHist\&folderName.;

/* Program parameters */
%let durInMin=1;  /* Input address minimum in days - value used in Step 03 */
%let durOutMin=1;  /* Output address minimum in days - value used in Step 04 */

libname RHISTLIB "&path.\SAS_Data";
ods pdf file="&path.\SAS_Reports\24_AddressUsage.pdf";


/* Get a copy of the final residential history dataset */
data ResHist;
    set RHISTLIB.ResHist;
run;
/* Get copies of the WeededAddrsIn and WeededAddrsOut datasets */
data WeededAddrsIn;
    set RHISTLIB.WeededAddrsIn;
run;
data WeededAddrsOut;
    set RHISTLIB.WeededAddrsOut;
run;
/* Get a copy of the original address dataset */
data Addrs_All;
    set RHISTLIB.Addrs_All;
run;
/* Get a copy of the single address dataset */
data SingleAddrs;
    set RHISTLIB.SingleAddrs;
run;


/* Generate PDF report */
title1 "24_AddressUsage";

title2 "Program parameters";
data temp_Parameters;
    length Parameter $25 Value $100;
    Parameter="studyType"; Value="&studyType."; output;
    Parameter="folderName"; Value="&folderName."; output;
    Parameter="durInMin"; Value="&durInMin."; output;
    Parameter="durOutMin"; Value="&durOutMin."; output;
run;
proc print data=temp_Parameters;
    id Parameter;
run;

title2 "Input addresses weeded (duration < &durInMin. days)";
/* Get stats by source and type */
proc means data=WeededAddrsIn NOPRINT MIN MEAN MAX;
    class AddrSource;
    id TotInAddrs;
    var Consol_Durdays;
    output out=WeededAddrsIn_summ
        MIN=Durdays_Min MEAN=Durdays_Mean MAX=Durdays_Max;
run;
data WeededAddrsIn_summ2;
    retain TotWeeded .;
    set WeededAddrsIn_summ;
    if _TYPE_ = 0 then do;
        TotWeeded = _FREQ_;
        if AddrSource = '' then AddrSource = '** Overall';
        end;
    PctOf_InAddrs = 100 * _FREQ_ / TotInAddrs;
    PctOf_Weeded = 100 * _FREQ_ / TotWeeded;
    format PctOf_InAddrs PctOf_Weeded 7.2;
    label Durdays_Min =;
    label Durdays_Mean =;
    label Durdays_Max =;
run;
proc sort data=WeededAddrsIn_summ2; by _TYPE_ descending AddrSource;
proc print data=WeededAddrsIn_summ2 split='_';
    id AddrSource;
    var _FREQ_ PctOf_InAddrs PctOf_Weeded Durdays_Min Durdays_Mean Durdays_Max;
run;


title2 "Output addresses dropped (overlap) or weeded (duration < &durOutMin. days)";
data WeededAddrsOut2;
    set WeededAddrsOut;
    length Action AddrSource $15;
    if Base_Durdays <= 0 then Action = 'Dropped';
    else Action = 'Weeded';
run;
/* Get stats by source and action */
proc means data=WeededAddrsOut2 NOPRINT MIN MEAN MAX;
    class AddrSource Action;
    id TotOutAddrs;
    var Base_Durdays;
    output out=WeededAddrsOut_summ
        MIN=Durdays_Min MEAN=Durdays_Mean MAX=Durdays_Max;
run;
data WeededAddrsOut_summ2;
    retain TotDropped TotWeeded .;
    set WeededAddrsOut_summ;
    if _TYPE_ = 2 then delete;
    /* if (_TYPE_ = 3) and (Action ^= 'Weeded') then delete; */
    if (_TYPE_ = 0) and Action = '' then Action = '** Overall';
    if (_TYPE_ in (0,1)) and AddrSource = '' then AddrSource = '** Overall';
    if (_TYPE_ = 1) and (Action = 'Dropped') then TotDropped = _FREQ_;
    if (_TYPE_ = 1) and (Action = 'Weeded') then TotWeeded = _FREQ_;
    PctOf_OutAddrs = 100 * _FREQ_ / TotOutAddrs;
    if TotDropped ^= . then
        PctOf_Dropped = 100 * _FREQ_ / TotDropped;
    if TotWeeded ^= . then
        PctOf_Weeded = 100 * _FREQ_ / TotWeeded;
    format PctOf_OutAddrs PctOf_Dropped PctOf_Weeded 7.2;
run;
proc sort data=WeededAddrsOut_summ2; by _TYPE_ Action descending AddrSource;
proc print data=WeededAddrsOut_summ2 split='_';
    id Action AddrSource;
    var _FREQ_ PctOf_OutAddrs PctOf_Dropped PctOf_Weeded Durdays_Min Durdays_Mean Durdays_Max;
run;


title2 "Original address records used in final address histories";
/* Identify which of the original address records have been used */
/* Combine the final history with the SingleAddrs dataset to identify used addresses */
proc sort data=ResHist; by AddrID; run;
proc sort data=SingleAddrs; by GrpID; run;
data Final_UsedAddrs;
    merge ResHist (in=inHist keep=AddrID
            rename=(AddrID=GrpID))
        SingleAddrs (in=inAddrs);
    by GrpID;
    if inHist;
    if not inAddrs then putlog "### Missing single addresses for group " GrpID;
    keep PersID GrpID AddrID;
run;
/* Combine with the full list of original addresses and flag used addresses */
proc sort data=Addrs_All; by AddrID; run;
proc sort data=Final_UsedAddrs; by AddrID; run;
data Addrs_All_Used;
    length PersID $8 AddrID $14 AddrSource $25;
    merge Addrs_All (in=inAll keep=PersID AddrID)
        Final_UsedAddrs (in=inUsed keep=AddrID);
    by AddrID;
    if inAll;
    if inUsed then Used = 1; else Used = 0;
    if substr(AddrID,9,2) = 'LN' then AddrSource = 'LexisNexis';
    else if substr(AddrID,9,2) = 'Ca' then do;
        if substr(AddrID,13,2) = 'Dx' then AddrSource = 'Cancer addr at diag';
        else if substr(AddrID,13,2) = 'Cu' then AddrSource = 'Cancer current addr';
        else AddrSource = 'Cancer addr other';
        end;
    else if substr(AddrID,9,2) = 'Co' then do;
        if substr(AddrID,13,2) = 'Bl' then AddrSource = 'Cohort addr at baseline';
        else if substr(AddrID,13,2) = 'Cu' then AddrSource = 'Cohort current addr';
        else if substr(AddrID,13,2) = 'Fu' then AddrSource = 'Cohort follow-up addr';
        else AddrSource = 'Cohort addr other';
        end;
    else AddrSource = cat('?? Unexpected: ',substr(AddrID,9,2));
run;
/* Generate summary table */
proc means data=Addrs_All_Used NOPRINT SUM;
    class AddrSource;
    var Used;
    output out=tempsumm_UsedAddrs SUM=Num_Used_Addrs;
run;
data tempsumm_UsedAddrs2;
    set tempsumm_UsedAddrs;
    if AddrSource = '' then AddrSource = '** Overall';
    Pct_Used_Addrs = 100 * Num_Used_Addrs / _FREQ_;
    format Pct_Used_Addrs 8.2;
    drop _TYPE_;
    rename _FREQ_ = Num_Orig_Addrs;
run;
proc print data=tempsumm_UsedAddrs2 split='_';
    id AddrSource;
run;


ods pdf close;
