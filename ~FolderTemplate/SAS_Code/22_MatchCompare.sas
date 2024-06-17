/* 22_MatchCompare - Optional step to compare Match*Pro results with SAS match results.
    Useful for selecting a final Match*Pro cutoff value.  Assumes we have run the
    SAS algorithm steps 01A and 01B and also run the Match*Pro address match process. */

options sysprintfont=("Courier New" 8) leftmargin=0.75in nocenter compress=no;

/* Specify study type, folder name, and data path here: */
%let studyType = CanReg;  /* Study type: cancer registry or cohort (CanReg|Cohort) */
%let folderName = DemoCanReg;  /* Folder name - used in path and PDF report output */
%let path=C:\Work\ResHist\&folderName.;

libname RHISTLIB "&path.\SAS_Data";
ods pdf file="&path.\SAS_Reports\22_MatchCompare.pdf";

/* Get copies of the MatchCombo and SAS Match datasets */
data Matchcombos;
    set RHISTLIB.Matchcombos;
run;
data SAS_Matches_in;
    set RHISTLIB.Matches_SAS;
run;

/* Read the Match*Pro match results */
data MPro_Matches_in;
    infile "&path.\MatchPro_Stuff\AddrMatch_Results.csv."
        delimiter=',' missover dsd lrecl=32727 firstobs=2;
    informat Match_Status $12.
        Total_Score best.
        File_1_ID $14.
        File_2_ID $14.
        Line_Number_1 best.
        Line_Number_2 best.
        File_1_LatLon $25.
        File_2_LatLon $25.;
    input Match_Status Total_Score File_1_ID File_2_ID
        Line_Number_1 Line_Number_2 File_1_LatLon File_2_LatLon;
run;

/* Clean up the SAS_Matches dataset and keep just what we need */
/* (for SAS matches, f1AddrID < f2AddrID) */
data SAS_Matches;
    set SAS_Matches_in;
    if f1AddrID >= f2AddrID then
        putlog "### Unexpected match pair with f1AddrID >= f2AddrID: " f1AddrID f2AddrID;
    keep PersID f1AddrID f2AddrID Match_Pattern;
    rename Match_pattern = SAS_MatchPattern;
run;

/* Clean up the MPro_Matches dataset and keep just what we need */
/* (for Match*Pro matches, File_1_ID > File_2_ID) */
data MPro_Matches;
    length PersID $8;
    set MPro_Matches_in;
    PersID = substr(File_1_ID,1,8);
    if File_1_ID <= File_2_ID then
        putlog "### Unexpected match pair with File_1_ID <= File_2_ID: " File_1_ID File_2_ID;
    keep PersID Total_Score Match_Status File_1_ID File_2_ID;
    rename File_1_ID = f2AddrID /* Switch f1 and f2 to match SAS */
        File_2_ID = f1AddrID /* Switch f1 and f2 to match SAS */
        Total_Score = MPro_Score
        Match_Status = MPro_Status;
run;

/* Macro to identify SAS and Match*Pro matches */
%MACRO IdenMatches(matchType=);
proc sort data=Matchcombos_wMatchInfo; by f1AddrID f2AddrID; run;
proc sort data=&matchType._Matches; by f1AddrID f2AddrID; run;
data Matchcombos_wMatchInfo;
    merge Matchcombos_wMatchInfo (in=inCombos)
        &matchType._Matches (in=inMatch drop=PersID);
    by f1AddrID f2AddrID;
    if inCombos;
    %if &matchType. = %quote(SAS) %then %do;
    if inMatch then SAS_Match = 1;
    %end; /* &matchType. = SAS */
    %else %do; /* &matchType. = MPro */
    if inMatch and ((MPro_Status = 'Match') or
        (MPro_Status = 'Uncertain')) then MPro_Match = 1;
    %end; /* &matchType. ^= MPro */
run;
%MEND IdenMatches;

/* Create a target dataset for the match indentification info */
data Matchcombos_wMatchInfo;
    set Matchcombos;
run;

%IdenMatches(matchType=SAS); /* Identify SAS matches */
%IdenMatches(matchType=MPro); /* Identify MatchPro matches */

/* Add overall match indicators etc. */
data Matchcombos_wMatchInfo2 /* All match combos */
    Matchcombos_wMProScore; /* Just the ones with a MPro score */
    /* We only get MPro scores for combos that have a score above the minimum output cutoff */
    set Matchcombos_wMatchInfo;
    /* Add info about when MPro scores are missing */
    if MPro_Score ^= . then HasMProScore = 'Y';
    if f1AddrSt = f2AddrSt then StateDiff = 0;
    else StateDiff = 1;
    ZIP5Diffs = 0; /* The number of ZIP5 digits that are different */
    do i = 1 to 5;
        if substr(f1AddrZIP,1,i) ^= substr(f2AddrZIP,1,i) then ZIP5Diffs+1;
        end;
    output Matchcombos_wMatchInfo2;
    if HasMProScore = 'Y' then output Matchcombos_wMProScore;
    label ZIP5Diffs = 'Number of digits that are different in the ZIP code';
    drop i;
run;

/* Sort the detailed match results by descending MPro_Score for inspection */
proc sort data=Matchcombos_wMatchInfo2;
    by descending MPro_Score;
run;

/* Create dataset with a summary of MPro scores */
proc means data=Matchcombos_wMProScore NOPRINT SUM;
    var SAS_Match;
    class MPro_Score;
    output out=MProScore_Summ (rename = (_FREQ_ = Num_Pairs))
        SUM=SAS_Matches;
run;

/* Calculate cumulative matches by descending MPro score */
proc sort data=MProScore_Summ; by _TYPE_ descending MPro_Score; run;
data MProScore_Summ2;
    length MPro_Score 8;
    retain TotPairs TotSASMatches .
        Cum_Pairs Cum_SASMatches Cum_FalsePos 0;
    set MProScore_Summ;
    if _TYPE_ = 0 then do;
        TotPairs = Num_Pairs;
        TotSASMatches = SAS_Matches;
        delete;
        end;
    if SAS_Matches = . then SAS_Matches = 0;
    Cum_Pairs = Cum_Pairs + Num_Pairs;
    Cum_SASMatches = Cum_SASMatches + SAS_Matches;
    Cum_FalsePos = Cum_FalsePos + (Num_Pairs - SAS_Matches);
    CumPct_Pairs = 100 * Cum_Pairs / TotPairs;
    CumPct_SASMatches = 100 * Cum_SASMatches / TotSASMatches;
    CumPct_FalsePos = 100 * Cum_FalsePos / TotPairs;
    format CumPct_Pairs CumPct_SASMatches CumPct_FalsePos 7.2;
    drop _TYPE_;
run;


/* Generate PDF report */
title1 "22_MatchCompare";

title2 "Program parameters";
data temp_Parameters;
    length Parameter $25 Value $100;
    Parameter="studyType"; Value="&studyType."; output;
    Parameter="folderName"; Value="&folderName."; output;
run;
proc print data=temp_Parameters;
    id Parameter;
run;

title2 "Summary statistics";
proc freq data=Matchcombos_wMatchInfo2;
    table SAS_Match / list missing;
    table MPro_Match / list missing;
    table SAS_Match*MPro_Match / list missing;
    table MPro_Match*MPro_Status / list missing;
    table SAS_Match*MPro_Match*SAS_MatchPattern / list missing;
run;
ods pdf STARTPAGE=NO;
proc means data=Matchcombos_wMatchInfo2 maxdec=4;
    var MPro_Score;
run;
ods pdf STARTPAGE=YES;

title2 "Info about match combos with and without MPro scores";
proc freq data=Matchcombos_wMatchInfo2;
    table HasMProScore*SAS_Match*MPro_Match / list missing;
    table HasMProScore*SAS_Match*MPro_Match*StateDiff / list missing;
run;

title2 "State and ZIP5 differences for match combos that match in either SAS or MPro";
proc freq data=Matchcombos_wMatchInfo2 (where=(SAS_Match=1 or MPro_Match=1));
    table ZIP5Diffs / list missing;
    table StateDiff*ZIP5Diffs / list missing;
run;
proc freq data=Matchcombos_wMatchInfo2 (where=(SAS_Match=1 or MPro_Match=1));
    table HasMProScore*SAS_Match*MPro_Match*StateDiff*ZIP5Diffs / list missing;
run;

/* Graph the results by descending Match*Pro score cutoff values */
title2 "Cumulative matches by descending Match*Pro score cutoff values";
ods graphics on / width=7in; /* Make graph wider (default is 6in) */
proc sgplot data=MProScore_Summ2 noborder /* noautolegend */;
    series x=MPro_Score y=CumPct_SASMatches /
        lineattrs=(pattern=solid color=green thickness=2pt)
        legendlabel="Cumulative percent of SAS matches";
    series x=MPro_Score y=CumPct_Pairs /
        lineattrs=(pattern=shortdash color=cx00309C thickness=2pt)
        legendlabel="Cumulative percent of address pairs";
    series x=MPro_Score y=CumPct_FalsePos /
        lineattrs=(pattern=mediumdash color=red thickness=2pt)
        legendlabel="Cumulative percent false positives";
    xaxis label="Match*Pro Score Cutoff" values=(42 to 0 by -3) reverse;
    yaxis label="Percent" values=(0 to 100 by 20) labelpos=top labelattrs=(color=grey)
        valueattrs=(color=grey);
    keylegend / location=inside position=topleft across=1 noborder;
run;
ods pdf STARTPAGE=YES;

title2 "Details of descending Match*Pro score cutoff values between 18 and 10";
/* Expected cutoff value is around 14 using Match*Pro version 2.4 */
proc print data=MProScore_Summ2 (where=(MPro_Score<=18 and MPro_Score>=10))
        split='_';
    id MPro_Score;
    var Num_Pairs SAS_Matches CumPct_:;
run;


ods pdf close;
