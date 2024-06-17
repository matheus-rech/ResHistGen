/* Step 03: Consolidate info from the addresses in the matched address groups:
    from- and to-dates, lat/lon, etc. Combine with unmatched addresses and
    optionally, trim dates for all addresses. */

options sysprintfont=("Courier New" 8) leftmargin=0.75in nocenter compress=no;

/* Specify study type, folder name, and data path here: */
%let studyType = Cohort;  /* Study type: cancer registry or cohort (CanReg|Cohort) */
%let folderName = DemoCohort;  /* Folder name - used in path and PDF report titles */
%let path=C:\Work\ResHist\&folderName.;

/* Program parameters */
%let geoLvlMissing = 9;  /* GeocodeLevel value for missing */
%let geoGrpDist = 100;  /* Group distance limit (in km, default=100).
    If the distance between geocoded points in a group is over this limit, assume there is
    an incorrect geocode and set the calculated preferred location to missing */
%let lowertrimpct=0;  /* Lower trimming value for consolidating address time frames */
%let uppertrimpct=100;  /* Upper trimming value for consolidating address time frames */
%let trimgrpsonly=True;  /* Restrict trimming of time frames to groups of addresses (True|False)? */
%let trimVital=True;  /* Trim time frames based on patient birth and death dates (True|False)? */
%let durInMin=1;  /* Input address minimum in days (32 = 1 month) */

libname RHISTLIB "&path.\SAS_Data";
ods pdf file="&path.\SAS_Reports\03_ConsolidateAddrs.pdf";


/* Get a copy of the matched address groups */
data MatchGroups;
    set RHISTLIB.MatchGroups;
run;
/* Get a copy of the address dataset */
data Addrs_All;
    set RHISTLIB.Addrs_All;
run;
/* Get a copy of the Persons dataset */
data Persons;
    set RHISTLIB.Persons;
run;

/* Decompose groups into individual address records */
data SingleAddrs;
    set MatchGroups;
    array OutAddr{50} OutAddr1-OutAddr50;
    i=1;
    do while (OutAddr(i) ^= '');
        AddrID = OutAddr(i);
        GrpAddrRef = OutAddr1; /* Use OutAddr1 as the address reference for this group */
        output;
        i+1;
        end;
    keep PersID AddrGrp AddrID GrpAddrRef GrpDist_km;
run;

/* Add address info (dates and geocodes) */
proc sort data=SingleAddrs; by PersID AddrID; run;
proc sort data=Addrs_all; by PersID AddrID; run;
data SingleAddrs2;
    merge SingleAddrs (in=inSingle)
        Addrs_all (in=inOrig);
    by PersID AddrID;
    if inSingle;
    if not inOrig then putlog '### Missing original address, PersID=' PersID ' AddrID=' AddrID;
run;

/* Identify unmatched addresses - addresses that were not matched in the combo dataset */
proc sort data=Addrs_all; by PersID AddrID; run;
proc sort data=SingleAddrs; by PersID AddrID; run;
data UnMatchedAddrs;
    merge Addrs_all (in=inAllAddrs)
        SingleAddrs (in=inMatched); /* Single matched addresses */
    by PersID AddrID;
    if inAllAddrs and not inMatched;
    GrpAddrRef = AddrID;
    keep PersID AddrID GrpAddrRef StreetNum StreetName AddrStreet AddrStreet_orig
        AddrCity AddrSt AddrZIP Lat Lon GeocodeLevel
        FromDate ToDate AddrPrty PrimBaseAddr;
run;

/* Append UnMatched addresses to SingleAddrs2 and add GrpID */
data SingleAddrs3;
    length PersID $8 AddrGrp 8 GrpID GrpAddrRef $14;
    set SingleAddrs2
        UnMatchedAddrs;
    if AddrGrp = . then GrpID = AddrID;
    else GrpID = PersID || 'Grp' || put(AddrGrp,z3.);
run;
proc sort data=SingleAddrs3;
    by PersID GrpID;
run;

/* For each address, write a pair of event records (start and end) */
data Events;
    length GrpID AddrID $14 EventDate 8 EventType $5;
    set SingleAddrs3;
    EventDate = FromDate;
    EventType = 'Start';
    output;
    EventDate = ToDate;
    EventType = 'End';
    output;
    format EventDate DATE9.;
    keep GrpID AddrID EventDate EventType;
run;

/* For each address group, create a set of time interval records from the event records,
    keeping track of how many addresses are active in each interval.  (Addresses not in
    a match group will have a single interval record.)  */
proc sort data=Events; by GrpID EventDate EventType AddrID; run;
data Intervals;
    length GrpID $14 IntvNum IntvFrom IntvTo AddrCount 8;
    retain IntvFrom . IntvNum AddrCount 0;
    set Events;
    by GrpID EventDate;
    if first.GrpID then do;
        if EventType ^= 'Start' then
            putlog "### Warning, first event not a Start event, " GrpID EventDate EventType AddrID;
        /* Start an interval record */
        IntvFrom = EventDate;
        AddrCount = AddrCount + 1;
        end;
    else /* not first.GrpID */ do;
        if first.EventDate then do;
            /* Write the previous interval record */
            IntvTo = EventDate;
            /* If interval ends with a Start event, subtract one day from IntvTo date */
            if EventType = 'Start' then IntvTo = IntvTo - 1;
            IntvNum = IntvNum + 1;
            IntvDurMos = intck('month',IntvFrom,IntvTo+1); /* Number of months in the interval */
            AddrMos = AddrCount * IntvDurMos;
            output;
            end; /* last.EventDate */
        if EventType = 'Start' then AddrCount = AddrCount + 1;
        if EventType = 'End' then AddrCount = AddrCount - 1;
        if last.EventDate then do;
            /* Start the next interval record */
            IntvFrom = EventDate;
            /* If interval starts with a End event, add one day to IntvFrom date */
            if EventType = 'End' then IntvFrom = IntvFrom + 1;
            end; /* last.EventDate */
        end; /* not first.GrpID */
    if last.GrpID then do;
        if EventType ^= 'End' then
            putlog "### Warning, last event not an End event, "
            GrpID EventDate EventType AddrID;
        if AddrCount ^= 0 then
            putlog "### Non-zero address count at end of group, "
            GrpID EventDate EventType AddrID AddrCount;
        /* Prep for next group */
        IntvFrom = .;
        IntvNum = 0;
        AddrCount = 0;
        end;
    format IntvFrom IntvTo DATE9.;
    keep GrpID IntvNum IntvFrom IntvTo AddrCount IntvDurMos AddrMos;
run;

/* For testing, run QC check on created intervals
proc sort data=Intervals; by GrpID IntvNum; run;
data _null_;
    retain prev_IntvTo .;
    set Intervals;
    by GrpID;
    if day(IntvFrom) ^= 1 then
        putlog "### Warning: IntvFrom not the first day of the month: " GrpID IntvNum IntvFrom;
    if day(IntvTo + 1) ^= 1 then
        putlog "### Warning: IntvTo not the last day of the month: " GrpID IntvNum IntvTo;
    if (prev_IntvTo ^= .) and (IntvFrom ^= prev_IntvTo + 1) then
        putlog "### Warning: IntvFrom not one day after the previous IntvTo: " GrpID IntvNum IntvFrom;
    if last.GrpID then prev_IntvTo = .;
    else prev_IntvTo = IntvTo;
run;
/* */

/* Get the total address-months covered by each address group */
proc means data=Intervals NOPRINT NWAY SUM;
    class GrpID;
    var AddrMos;
    output out=IntvGrpAddrMos (drop=_TYPE_ _FREQ_) SUM=GrpAddrMos;
run;

/* Add GrpAddrMos to the Intervals dataset and calculate the cumulative percent */
proc sort data=Intervals; by GrpID IntvNum; run;
proc sort data=IntvGrpAddrMos; by GrpID; run;
data Intervals2;
    retain CumuAddrMos 0;
    merge Intervals (in=inIntv)
        IntvGrpAddrMos (in=inSum);
    by GrpID;
    if inIntv;
    if not inSum then putlog '### Address-month sum missing, GrpID=' GrpID;
    if GrpAddrMos ^= 0 then do;
        CumuAddrMos = CumuAddrMos + AddrMos;
        CumuPct = (CumuAddrMos * 100) / GrpAddrMos;
        end;
    if last.GrpID then CumuAddrMos = 0;
    format CumuAddrMos 8.1 CumuPct 8.3;
    drop CumuAddrMos; /* Keep for testing */
run;

/* Recombine intervals into groups and, for each group, set Consol_FromDate
    and Consol_ToDate based on trimming parameters */
proc sort data=Intervals2; by GrpID IntvNum; run;
data Addrs_Consol_Dates;
    length GrpID $14 Consol_FromDate Consol_ToDate 8;
    retain Consol_FromDate Consol_ToDate . PriorAddrMos MaxActAddrs 0;
    set Intervals2;
    by GrpID;
    LowerLimit = &lowertrimpct.;
    UpperLimit = &uppertrimpct.;
    %if &trimgrpsonly. = %quote(True) %then %do;
        if substr(GrpID,9,3) ^= 'Grp' then do;
            LowerLimit = 0;
            UpperLimit = 100;
            end;
    %end;
    if (Consol_FromDate = .) and (CumuPct >= LowerLimit) then do;
        NeededAddrMos = GrpAddrMos * LowerLimit / 100;
        NeededDurMos = floor((NeededAddrMos - PriorAddrMos) / AddrCount);
        Consol_FromDate = intnx('month',IntvFrom,NeededDurMos);
        end;
    /* Special case: we've already set Consol_FromDate but we are exactly at LowerLimit
        and there is an interval with zero addresses */
    if (Consol_FromDate ^= .) and (CumuPct = LowerLimit) and (AddrCount = 0) then do;
        Consol_FromDate = IntvTo + 1;
        end;
    if (Consol_ToDate = .) and (CumuPct >= UpperLimit) then do;
        NeededAddrMos = GrpAddrMos * UpperLimit / 100;
        NeededDurMos = ceil((NeededAddrMos - PriorAddrMos) / AddrCount);
        Consol_ToDate = intnx('month',IntvFrom,NeededDurMos)-1;
        end;
    PriorAddrMos = PriorAddrMos + AddrMos;
    MaxActAddrs = max(MaxActAddrs,AddrCount);
    if last.GrpID then do;
        output;
        Consol_FromDate = .;
        Consol_ToDate = .;
        PriorAddrMos = 0;
        MaxActAddrs = 0;
        end;
    label MaxActAddrs = 'Maximum number of address records active at one time';
    keep GrpID Consol_FromDate Consol_ToDate MaxActAddrs
        /* LowerLimit UpperLimit /* Keep for testing */;
    format Consol_FromDate Consol_ToDate DATE9.;
run;

/* For testing, run QC check on combined dates
data _null_;
    set Addrs_Consol_Dates;
    if day(Consol_FromDate) ^= 1 then
        putlog "### Warning: Consol_FromDate not the first day of the month: " GrpID Consol_FromDate;
    if day(Consol_ToDate + 1) ^= 1 then
        putlog "### Warning: Consol_ToDate not the last day of the month: " GrpID Consol_ToDate;
run;
/* */

/* Optionally trim Consol_FromDate and Consol_ToDate based on birth and death dates */
%if &trimVital. = %quote(True) %then %do;
/* Add PersID */
data Addrs_Consol_Dates2;
    length PersID $8;
    set Addrs_Consol_Dates;
    PersID = substr(GrpID,1,8);
run;
/* Add birth and death dates and trim as needed */
proc sort data=Addrs_Consol_Dates2; by PersID; run;
proc sort data=Persons; by PersID; run;
data Addrs_Consol_Dates3;
    merge Addrs_Consol_Dates2 (in=inIntv)
        Persons (in=inVital keep=PersID Status DeathDate BirthDate);
    by PersID;
    if inIntv;
    if not inVital then putlog '### Missing birth and death dates, PersID=' PersID;
    if (BirthDate > Consol_FromDate) then do;
        Consol_FromDate = BirthDate;
        TrimBirthFrom = 1;
        end;
    if (Status = 'Died') and (DeathDate < Consol_ToDate) then do;
        Consol_ToDate = DeathDate;
        TrimDeathTo = 1;
        end;
    drop Status BirthDate DeathDate; /* Comment out for testing */
run;
%end;
%if &trimVital. ^= %quote(True) %then %do;
/* Addrs_Consol_Dates3 is just a copy of Addrs_Consol_Dates with PersID added
    and vital status info set to missing */
data Addrs_Consol_Dates3;
    length PersID $8;
    set Addrs_Consol_Dates;
    PersID = substr(GrpID,1,8);
    Alive = .; DeathDate = .; BirthDate = .;
    TrimBirthFrom = .; TrimDeathTo = .;
run;
%end;

/* Recombine single addresses into groups and, for each group,
    calculate preferred location and add priorities and counts */
proc sort data=SingleAddrs3; by GrpID AddrID; run;
data Addrs_Consol_Locs;
    length PersID $8 GrpID GrpAddrRef $14 AddrGrp
        num_in num_usedlocs num_LN num_Evnt 8 Pref_GeoLevel $16;
    retain num_in num_usedlocs num_LN num_Evnt num_Base 0
        Pref_Lat Pref_Lon . Pref_GeoLevel ''
        AddrPrty_Grp 0 PrimBaseAddr_Grp '';
    set SingleAddrs3;
    by GrpID;
    num_in+1;
    if substr(AddrID,9,2) = 'LN' then num_LN = num_LN + 1;
    else if substr(AddrID,9,2) in ('Ca','Co') then num_Evnt = num_Evnt + 1;
    if substr(AddrID,13,2) in ('Dx','Bl') then num_Base = num_Base + 1;
    if Pref_GeoLevel = '' then do;
        Pref_Lat = Lat;
        Pref_Lon = Lon;
        Pref_GeoLevel = GeocodeLevel;
        num_usedlocs = 1;
        end;
    else if substr(GeocodeLevel,1,1) < substr(Pref_GeoLevel,1,1) then do;
        Pref_Lat = Lat;
        Pref_Lon = Lon;
        Pref_GeoLevel = GeocodeLevel;
        num_usedlocs = 1;
        end;
    else if (GeocodeLevel = Pref_GeoLevel) and
            (substr(GeocodeLevel,1,1) ^= "&geoLvlMissing.") then do;
        if (Pref_Lat = .) or (Lat = .) or (Pref_Lon = .) or (Lon = .) then
            putlog '### Unexpected missing lat/lon value1, GrpID=' GrpID;
        Pref_Lat = Pref_Lat + Lat; /* Sum for later calculation of the average */
        Pref_Lon = Pref_Lon + Lon; /* Sum for later calculation of the average */
        num_usedlocs+1;
        end;
    /* Else none of the above - do nothing */
    /* Set priority */
    AddrPrty_Grp = max(AddrPrty,AddrPrty_Grp);
    if PrimBaseAddr = 'Y' then PrimBaseAddr_Grp = 'Y';
    if last.GrpID then do;
        if num_usedlocs = 0 then putlog '### Unexpected: no selected locations, GrpID=' GrpID;
        if num_usedlocs > 1 then do;
            if (Pref_Lat = .) or (Pref_Lon = .) then
                putlog '### Unexpected missing lat/lon value2, GrpID=' GrpID;
            Pref_Lat = Pref_Lat / num_usedlocs; /* Calculate the average */
            Pref_Lon = Pref_Lon / num_usedlocs; /* Calculate the average */
            end;
        /* If the distance between geocoded points in a group is over &geoGrpDist. km,
            assume there is an incorrect geocode and don't use the calculated preferred location. */
        if (GrpDist_km ^= .) and (GrpDist_km > &geoGrpDist.) then do;
            Pref_GeoLevel = '9:LargeGrpDist';
            Pref_Lat = .;
            Pref_Lon = .;
            end;
        NumAddrs = num_in;
        NumLN = num_LN;
        NumEvnt = num_Evnt;
        NumBase = num_Base;
        output;
        num_in=0; num_usedlocs=0; num_LN=0; num_Evnt=0; num_Base=0;
        Pref_Lat=.; Pref_Lon=.; Pref_GeoLevel='';
        AddrPrty_Grp=0; PrimBaseAddr_Grp='';
        end;
    label GrpDist_km = 'Max distance between geocoded points in this group (in km)';
    label NumAddrs = 'Number of original address records';
    label NumLN = 'Number of LexisNexis address records';
    label NumEvnt = "Number of &studyType. event address records";
    %if &studyType. = %quote(CanReg) %then %do; /* Cancer patient data */
    label NumBase = "Number of diagnosis event address records";
    %end; /* Cancer patient data */
    %if &studyType. = %quote(Cohort) %then %do; /* Cohort participant data */
    label NumBase = "Number of baseline event address records";
    %end; /* Cohort participant data */
    keep PersID GrpID AddrGrp GrpAddrRef NumAddrs NumLN NumEvnt NumBase
        Pref: GrpDist_km AddrPrty_Grp PrimBaseAddr_Grp;
    rename
        AddrPrty_Grp = AddrPrty
        PrimBaseAddr_Grp = PrimBaseAddr;
run;

/* Merge the two consolidated address datasets, add an AddrSource variable,
    and add consolidated date duration variables */
proc sort data=Addrs_Consol_Dates3; by PersID GrpID; run;
proc sort data=Addrs_Consol_Locs; by PersID GrpID; run;
data Addrs_Consol;
    length PersID $8 AddrGrp 8 GrpID GrpAddrRef $14 AddrSource $20;
    merge Addrs_Consol_Dates3 (in=inDates)
        Addrs_Consol_Locs (in=inLocs);
    by PersID GrpID;
    if inDates and not inLocs then
        putlog '### Missing consolidated location info, GrpID=' GrpID;
    if inLocs and not inDates then
        putlog '### Missing consolidated date info, GrpID=' GrpID;
    if substr(GrpID,9,2) = 'Gr' then AddrSource = 'Consol group';
    else if substr(GrpID,9,2) = 'Ca' then AddrSource = 'Single can evnt addr';
    else if substr(GrpID,9,2) = 'Co' then AddrSource = 'Single coh evnt addr';
    else if substr(GrpID,9,2) = 'LN' then AddrSource = 'Single LN addr';
    else AddrSource = '** Unknown **';
    Consol_DurDays = Consol_ToDate - Consol_FromDate + 1;
    Consol_DurYears = yrdif(Consol_FromDate,Consol_ToDate+1,'ACT/ACT');
    label Consol_DurDays = 'Days at this address after consolidation and trimming';
    label Consol_DurYears = 'Years at this address after consolidation and trimming';
run;

/* Weed out short duration addresses based on "&durInMin" as well as any with missing date info */
data Addrs_Consol2 WeededAddrsIn (keep=GrpID AddrSource Num: MaxActAddrs Consol_Durdays TotInAddrs);
    set Addrs_Consol nobs=nobsIn;
    TotInAddrs = nobsIn; /* For weeding stats */
    if (Consol_Durdays = .) or (Consol_Durdays < &durInMin.) then output WeededAddrsIn;
    else output Addrs_Consol2;
    label TotInAddrs = 'Number of input addresses before weeding';
run;


/* Keep a copy of the final consolidated addresses for Step 04 */
options compress=yes;
data RHISTLIB.Addrs_Consol (label="Step 03: Final consolidated addresses");
    set Addrs_Consol2;
run;
/* Keep a copy of the SingleAddrs and WeededAddrsIn datasets for optional reporting Step 24 */
data RHISTLIB.SingleAddrs (label="Step 03: Single addresses not in an address group");
    set SingleAddrs3;
run;
data RHISTLIB.WeededAddrsIn (label="Step 03: Addresses weeded before history generation");
    set WeededAddrsIn;
run;
options compress=no;


/* Generate PDF report */
title1 "03_ConsolidateAddrs";

title2 "Program parameters";
data temp_Parameters;
    length Parameter $25 Value $100;
    Parameter="studyType"; Value="&studyType."; output;
    Parameter="folderName"; Value="&folderName."; output;
    Parameter="geoLvlMissing"; Value="&geoLvlMissing."; output;
    Parameter="geoGrpDist"; Value="&geoGrpDist."; output;
    Parameter="lowertrimpct"; Value="&lowertrimpct."; output;
    Parameter="uppertrimpct"; Value="&uppertrimpct."; output;
    Parameter="trimgrpsonly"; Value="&trimgrpsonly."; output;
    Parameter="trimVital"; Value="&trimVital."; output;
    Parameter="durInMin"; Value="&durInMin."; output;
run;
proc print data=temp_Parameters;
    id Parameter;
run;

title2 "Final consolidated address info - with unmatched addresses";
proc freq data=RHISTLIB.Addrs_Consol;
    table AddrSource / missing;
    table NumAddrs / missing;
    table MaxActAddrs / missing;
    table NumLN / missing;
    table NumEvnt / missing;
    table NumBase / missing;
    table TrimBirthFrom / missing;
    table TrimDeathTo / missing;
    table AddrPrty*PrimBaseAddr / list missing;
    table Pref_GeoLevel / missing;
    table AddrPrty*PrimBaseAddr*Pref_GeoLevel / list missing;
run;
ods pdf STARTPAGE=NO;
proc means data=RHISTLIB.Addrs_Consol maxdec=2 N MIN MEAN MAX;
    var Consol_DurDays Consol_DurYears
        NumAddrs MaxActAddrs NumLN NumEvnt NumBase GrpDist_km;
run;
/* Number of addresses (rows) per person */
proc summary data=RHISTLIB.Addrs_Consol noprint nway;
    class PersID;
    output out=Summ_PersID;
run;
data Summ_PersID2;
    set Summ_PersID;
    Num_MergedAddrs = _FREQ_;
    drop _TYPE_ _FREQ_;
    label Num_MergedAddrs = 'Number of addresses (rows) per person';
run;
proc freq data=Summ_PersID2;
    table Num_MergedAddrs / missing;
run;
ods pdf STARTPAGE=YES;

title2 "Consolidated groups with GrpDist > &geoGrpDist. km (likely errors in geocoding)";
data temp_LargeGrpDist;
    set RHISTLIB.Addrs_Consol;
    if GrpDist_km > &geoGrpDist.;
run;
proc print data=temp_LargeGrpDist;
    id GrpID;
    var GrpDist_km Pref_GeoLevel AddrPrty;
run;


ods pdf close;
