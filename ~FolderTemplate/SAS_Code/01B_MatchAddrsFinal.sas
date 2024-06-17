/* Step 01B: Match addresses using SAS part B: add manual review results (if any)
    and set final match flags */

options sysprintfont=("Courier New" 8) leftmargin=0.75in nocenter compress=no;

/* Specify study type, folder name, and data path here: */
%let studyType = CanReg;  /* Study type: cancer registry or cohort (CanReg|Cohort) */
%let folderName = DemoCanReg;  /* Folder name - used in path and PDF report output */
%let path=C:\Work\ResHist\&folderName.;

/* Program parameters */
%let manReview = No;        /* Was manual review performed (Yes|No)? */
/* Matching thresholds */
%let StNameDist = 1000;     /* Streetname match distance threshold in meters */
%let GeoLvlMax = 2;         /* Maximum geocoding precision level for streetname match */

libname RHISTLIB "&path.\SAS_Data";
ods pdf file="&path.\SAS_Reports\01B_MatchAddrsFinal.pdf";


/* Get a copy of the match combo dataset and the original addresses */
data Matchcombos;
    set RHISTLIB.Matchcombos;
run;
data Addrs_All;
    set RHISTLIB.Addrs_All;
run;

/* Explore frequencies if desired:
proc freq data=Matchcombos;
    tables StreetName_match / missing;
run;
*/

%if &manReview. = %quote(Yes) %then %do;
/* Read the StreetName manual review results */
data ReviewResults;
    infile "&path.\SAS_Data\Matchcombos_ReviewResults.csv"
        delimiter=',' missover dsd lrecl=32727 firstobs=2;
    informat match_score best.
        f1StreetNum $10.
        f1StreetName $50.
        f1AddrCity $50.
        f1AddrSt $2.
        f2StreetNum $10.
        f2StreetName $50.
        f2AddrCity $50.
        f2AddrSt $2.
        PersID $8.
        f1AddrID $14.
        f2AddrID $14.;
    input match_score f1StreetNum f1StreetName f1AddrCity f1AddrSt
        f2StreetNum f2StreetName f2AddrCity f2AddrSt
        PersID f1AddrID f2AddrID;
run;
/* Merge the StreetName manual review results */
proc sort data=Matchcombos nodupkeys; by f1AddrID f2AddrID; run;
proc sort data=ReviewResults nodupkeys; by f1AddrID f2AddrID; run;
data Matchcombos2;
    merge Matchcombos (in=inOrig)
        ReviewResults (in=inRev keep=f1AddrID f2AddrID);
    by f1AddrID f2AddrID;
    if inRev and not inOrig then putlog '*** Missing original combo for ' f1AddrID f2AddrID;
    if inRev and inOrig then StreetName_match = 1;
    if not inRev and inOrig and (StreetName_match = .) then StreetName_match = 0;
    if StreetName_match = . then putlog '*** Unexpected missing StreetName_match flag for ' f1AddrID f2AddrID;
run;
%end; /* &manReview. = Yes */
%else %do; /* &manReview. ^= Yes */
data Matchcombos2;
    set Matchcombos;
run;
%end; /* &manReview. ^= Yes */


/* Set final match flags and identify matches with alternative city names */
data Matchcombos3;
    retain AltCityCount 0;
    set Matchcombos2 end=eofIn;
    /* Special test for alternative city names - override the city match flag */
    if City_match = 0 and StreetName_match = 1 and LatLon_dist ^= . and LatLon_dist < 100 then do;
        City_match = 1; /* Override the city match flag */
        AltCityCount = AltCityCount +1;
        /* If desired, include details in the log:
        putlog "### Alternative city name match: "
            f1AddrID f2AddrID f1AddrST f1AddrZIP f1AddrCity '/ ' f2AddrCity;
        /* */
        end; /* City match override for alternative city name */
    if StreetNum_match and StreetName_match and ((City_match and StAbbr_match) or (ZIP5_match)) then
        Full_match = 1;
    else Full_match = 0;
    if StreetName_match and ((City_match and StAbbr_match) or (ZIP5_match)) then
        StreetCityState_match = 1;
    else StreetCityState_match = 0;
    if (City_match and StAbbr_match) or ZIP5_match then
        CityState_match = 1;
    else CityState_match = 0;
    if eofIn then do;
        putlog "### Note: number of alternative city matches assigned: "
            AltCityCount 'of ' _N_;
        end;
    output Matchcombos3;
    drop=AltCityCount;
run;

/* Select the true matches */
data TrueMatches;
    set Matchcombos3;
    Match_pattern = put(Full_match,1.) || '-' ||
        put(StreetCityState_match,1.) || '-' ||
        put(CityState_match,1.) || '-' ||
        put(StAbbr_match,1.);
    /* Keep only full or street-level matches */
    if (Match_pattern ^= '1-1-1-1') and (Match_pattern ^= '0-1-1-1') then delete;
    f1GeoLvlNum = input(substr(f1GeocodeLevel,1,1),BEST.);
    f2GeoLvlNum = input(substr(f2GeocodeLevel,1,1),BEST.);
    /* Delete street-level matches with good geocodes where the distance is more than &StNameDist. meters */
    if (Match_pattern = '0-1-1-1') and
        (f1GeoLvlNum <= &GeoLvlMax.) and (f2GeoLvlNum <= &GeoLvlMax.) and
        (LatLon_dist > &StNameDist.) then delete;
    keep PersID f1: f2: LatLon_dist Match_pattern;
    format LatLon_dist 10.3;
run;


/* Keep a copy of the TrueMatches */
options compress=yes;
data RHISTLIB.Matches_SAS (label="Step 01B: Pairs of matched addresses from SAS matching process");
    set TrueMatches;
run;
options compress=no;


/* Generate PDF report */
title1 "01B_MatchAddrsFinal";

title2 "Program parameters";
data temp_Parameters;
    length Parameter $25 Value $100;
    Parameter="studyType"; Value="&studyType."; output;
    Parameter="folderName"; Value="&folderName."; output;
    Parameter="manReview"; Value="&manReview."; output;
    Parameter="StNameDist"; Value="&StNameDist."; output;
    Parameter="GeoLvlMax"; Value="&GeoLvlMax."; output;
run;
proc print data=temp_Parameters;
    id Parameter;
run;

title2 "Summary statistics for final SAS matches";
proc freq data=TrueMatches;
    table Match_pattern / missing;
    table f1GeocodeLevel*f2GeocodeLevel / list missing;
    table f1AddrSt*f2AddrSt / list missing;
    table f1SeqNo / missing;
    table f2SeqNo / missing;
run;


ods pdf close;
