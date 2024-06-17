/* Step 01A: Match addresses using SAS part A: create dataset of combination pairs by PersID
    and flag matches and possible matches */

options sysprintfont=("Courier New" 8) leftmargin=0.75in nocenter compress=no;

/* Specify study type, folder name, and data path here: */
%let studyType = Cohort;  /* Study type: cancer registry or cohort (CanReg|Cohort) */
%let folderName = DemoCohort;  /* Folder name - used in path and PDF report titles */
%let path=C:\Work\ResHist\&folderName.;

/* Program parameters */
/* Matching thresholds */
/* In most cases, we recommend StrName* thresholds of 80/80/80 with no manual match review */
%let StrNameHigh = 80;         /* Street name high threshold (accept match, default=80) */
%let StrNameLowSameCity = 80;  /* Street name low threshold same city (reject match, default=80) */
%let StrNameLowDiffCity = 80;  /* Street name low threshold different city (reject match, default=80) */
/* StrName* threshold defaults of 80/80/80 for a match with no manual review */
/* StrName* recommended thresholds of 90/30/60 for a match with manual review */
%let CitySpedis = 30;          /* City spelling distance threshold (accept if less than) */
%let DistThresh = 0;           /* Distance matching threshold in meters */
%let GeoLvlMax = 2;            /* Maximum geocoding precision level for distance matching */

libname RHISTLIB "&path.\SAS_Data";
ods pdf file="&path.\SAS_Reports\01A_MatchAddrsPrep.pdf";

/* Get a copy of the address dataset */
data Addrs_All;
    set RHISTLIB.Addrs_All;
run;

/* Sort and check for duplicate keys - should not be any */
proc sort data=Addrs_All nodupkeys; by PersID AddrID; run;

/* Add sequence numbers by PersID to identify symmetric pairs in the cross-product */
data Addrs_All2;
    retain SeqNo 0;
    set Addrs_All;
    by PersID;
    SeqNo = SeqNo + 1;
    output;
    if last.PersID then SeqNo = 0;
run;


/* Generate combinations within PersID and identify possible matches */

/* Create cross-product of all combinations by PersID */
proc sql;
 create table MatchCombos as
 select f1.PersID,
        f1.AddrID as f1AddrID,
        f1.StreetNum as f1StreetNum,
        f1.StreetName as f1StreetName,
        f1.AddrCity as f1AddrCity,
        f1.AddrSt as f1AddrSt,
        f1.AddrZIP as f1AddrZIP,
        f1.GeocodeLevel as f1GeocodeLevel,
        f1.Lat as f1Lat,
        f1.Lon as f1Lon,
        f1.SeqNo as f1SeqNo,
        f2.AddrID as f2AddrID,
        f2.StreetNum as f2StreetNum,
        f2.StreetName as f2StreetName,
        f2.AddrCity as f2AddrCity,
        f2.AddrSt as f2AddrSt,
        f2.AddrZIP as f2AddrZIP,
        f2.GeocodeLevel as f2GeocodeLevel,
        f2.Lat as f2Lat,
        f2.Lon as f2Lon,
        f2.SeqNo as f2SeqNo
  from Addrs_All2 as f1,
       Addrs_All2 as f2
  where (f1.PersID = f2.PersID) and
        (f1.SeqNo < f2.SeqNo) /* Eliminate symmetric pairs (a & b ) versus (b & a) */;
quit;

/* Sort by f1AddrID and f2AddrID */
proc sort data=MatchCombos; by f1AddrID f2AddrID; run;

/* Add match score for StreetName based on SPEDIS, SOUNDEX, and COMPARE values */
data MatchCombos2;
    set MatchCombos /* (obs=20000) */;
    /* Delete records where f1AddrID = f2AddrID */
    if f1AddrID = f2AddrID then delete;
    /* Match score for StreetName */
    spedis_value = spedis(f1StreetName, f2StreetName); /* cost to convert */
    sound_f1 = soundex(f1StreetName);
    sound_f2 = soundex(f2StreetName);
    /* See if soundex value is embedded in either value */
    if (0 ne index( trim(substr(sound_f1,2 )) , trim(substr(sound_f2,2 )) ) )
    or (0 ne index( trim(substr(sound_f2,2 )) , trim(substr(sound_f1,2 )) ) )
    then sound_match = 1 ; /* we have a strong likely match based upon soundex */
    compare_score = abs(compare(strip(f1StreetName), strip(f2StreetName), 'IL:'));
    match_score = 95 - min(spedis_value,95);
    if sound_match then match_score = match_score + 5;
    if compare_score = 0 then /* Shortest matches first part of longest */
        match_score = max(match_score, 80);
    else match_score = min(match_score + 2 *(compare_score-1), 90);
    /* Override the match score if either street name is blank */
    if (f1StreetName = '') or (f2StreetName = '') then match_score = 0;
    /* Calculate the geographic distance between them in meters */
    if (f1Lat ^= .) and (f1Lon ^= .) and (f2Lat ^= .) and (f2Lon ^= .) then
        LatLon_dist = geodist(f1Lat, f1Lon, f2Lat, f2Lon) * 1000; /* Distance in meters */
    f1GeoLvlNum = input(substr(f1GeocodeLevel,1,1),best.);
    f2GeoLvlNum = input(substr(f2GeocodeLevel,1,1),best.);
    /* Pre-mark the likely matches and non-matches */
    if match_score >= &StrNameHigh. then StreetName_match = 1;
    else if (LatLon_dist <= &DistThresh.) and
        (f1GeoLvlNum <= &GeoLvlMax.) and (f2GeoLvlNum <= &GeoLvlMax.)
        then StreetName_match = 1;
    else if (match_score < &StrNameLowDiffCity.) and (spedis(f1AddrCity, f2AddrCity) > &CitySpedis.)
        then StreetName_match = 0;
    else if (match_score < &StrNameLowSameCity.) then StreetName_match = 0;
    /* Otherwise, StreetName_match will be missing => manual review */
    drop sound_f1 sound_f2 f1GeoLvlNum f2GeoLvlNum;
run;

/* Add other field matching info */
data MatchCombos3;
    set MatchCombos2;
    if (f1StreetNum = f2StreetNum) and (f1StreetNum ^= '') then StreetNum_match = 1;
    else StreetNum_match = 0;
    if (spedis(f1AddrCity, f2AddrCity) <= &CitySpedis.) and (f1AddrCity ^= '') then City_match = 1;
    else City_match = 0;
    if (f1AddrSt = f2AddrSt) and (f1AddrSt ^= '') then StAbbr_match = 1;
    else StAbbr_match = 0;
    if (substr(f1AddrZIP,1,5) = substr(f2AddrZIP,1,5)) and
        (substr(f1AddrZIP,1,5) ^= '') then ZIP5_match = 1;
    else ZIP5_match = 0;
run;

/* Get the StreetName matches that need manual review */
data MatchCombos_rev;
    set MatchCombos3;
    if StreetName_match = .;
run;

/* Specify the order of the variables */
proc sql;
    create table MatchCombos_rev2 as
    select match_score,
        f1StreetNum, f1StreetName, f1AddrCity, f1AddrSt,
        f2StreetNum, f2StreetName, f2AddrCity, f2AddrSt,
        PersID, f1AddrID, f2AddrID
    from MatchCombos_rev;
quit;
/* run; */


/* Keep copy of the match combo dataset for after the manual review */
options compress=yes;
data RHISTLIB.Matchcombos (label="Step 01A: Pairs of addresses by PersID for matching");
    set MatchCombos3;
run;
options compress=no;

/* Export StreetName review data for manual review */
/* For manual review, create a copy of the file called "Matchcombos_ReviewResults.csv"
    and delete rows where the street name is not a match (don't worry about the street number) */
PROC EXPORT DATA= MatchCombos_rev2
            OUTFILE= "&path.\SAS_Data\Matchcombos_ToBeReviewed.csv"
            DBMS=CSV REPLACE;
run;


/* Generate PDF report */
title1 "01A_MatchAddrsPrep";

title2 "Program parameters";
data temp_Parameters;
    length Parameter $25 Value $100;
    Parameter="studyType"; Value="&studyType."; output;
    Parameter="folderName"; Value="&folderName."; output;
    Parameter="StrNameHigh"; Value="&StrNameHigh."; output;
    Parameter="StrNameLowSameCity"; Value="&StrNameLowSameCity."; output;
    Parameter="StrNameLowDiffCity"; Value="&StrNameLowDiffCity."; output;
    Parameter="CitySpedis"; Value="&CitySpedis."; output;
    Parameter="DistThresh"; Value="&DistThresh."; output;
    Parameter="GeoLvlMax"; Value="&GeoLvlMax."; output;
run;
proc print data=temp_Parameters;
    id Parameter;
run;

title2 "Summary statistics for match address combinations";
proc freq data=MatchCombos3;
    tables StreetNum_match / missing;
    tables StreetName_match / missing;
    tables City_match / missing;
    tables StAbbr_match / missing;
    tables ZIP5_match / missing;
run;
proc means data=MatchCombos3 maxdec=2;
    var match_score LatLon_dist;
run;
proc univariate data=MatchCombos3; /* NEXTROBS=0 /* No extreme value obs */;
    var match_score;
    histogram match_score;
run;


ods pdf close;
