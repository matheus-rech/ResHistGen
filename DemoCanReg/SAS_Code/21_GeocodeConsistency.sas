/* Step 21: Optional step to examine the consistency of geocodes when there is
    more than one geocode for a particular address.  Assumes 00_LoadAndClean has been run. */

options sysprintfont=("Courier New" 8) leftmargin=0.75in nocenter compress=no;

/* Specify study type, folder name, and data path here: */
%let studyType = CanReg;  /* Study type: cancer registry or cohort (CanReg|Cohort) */
%let folderName = DemoCanReg;  /* Folder name - used in path and PDF report output */
%let path=C:\Work\ResHist\&folderName.;

libname RHISTLIB "&path.\SAS_Data";
ods pdf file="&path.\SAS_Reports\21_GeocodeConsistency.pdf";

/* Get a copy of the address dataset */
data Addrs_All;
    set RHISTLIB.Addrs_All;
run;

/* Clean up and keep just what we need */
data Geocodes_all;
    set Addrs_All;
    if Lat ^= . then HaveLat = 'Y'; else HaveLat = 'N';
    if Lon ^= . then HaveLon = 'Y'; else HaveLon = 'N';
    HaveLatLon = HaveLat || HaveLon;
    aptidx = index(AddrStreet,' APT ');
    if aptidx > 1 then AddrStreet = substr(AddrStreet,1,aptidx-1);
    aptidx = index(AddrStreet,' STE ');
    if aptidx > 1 then AddrStreet = substr(AddrStreet,1,aptidx-1);
    aptidx = index(AddrStreet,' LOT ');
    if aptidx > 1 then AddrStreet = substr(AddrStreet,1,aptidx-1);
    aptidx = index(AddrStreet,' UNIT ');
    if aptidx > 1 then AddrStreet = substr(AddrStreet,1,aptidx-1);
    keep AddrID AddrSource AddrStreet AddrCity AddrSt AddrZip
        HaveLatLon GeocodeLevel Lat Lon;
run;

/* Sort to make sure AddrID is unique */
proc sort data=Geocodes_all nodupkeys; by AddrID; run;

/* Get count of records for each address */
proc freq data=Geocodes_all noprint;
    table AddrSt*AddrCity*AddrStreet*HaveLatLon / out=Geocodes_freq;
run;
proc sort data=Geocodes_freq; by AddrSt AddrCity AddrStreet HaveLatLon; run;
data Geocodes_freq2;
    retain count_addr count_latlon 0;
    set Geocodes_freq;
    by AddrSt AddrCity AddrStreet;
    count_addr = count_addr + COUNT;
    if HaveLatLon = 'YY' then count_latlon = count_latlon + COUNT;
    if last.AddrStreet then do;
        output;
        count_addr=0; count_latlon=0;
        end;
    drop HaveLatLon COUNT PERCENT;
run;

/* Merge address counts with geocoded addresses and keep just those with multiple records */
proc sort data=Geocodes_all; by AddrSt AddrCity AddrStreet; run;
proc sort data=Geocodes_freq2; by AddrSt AddrCity AddrStreet; run;
data Geocodes_mult;
    length AddrID $14;
    merge Geocodes_all (in=inGeo)
        Geocodes_freq2 (in=inFreq);
    by AddrSt AddrCity AddrStreet;
    if inFreq and not inGeo then
        putlog "### Unexpected address count for address: " AddrStreet AddrCity AddrSt;
    if inGeo;
    if count_addr > 1;
run;

/* Get summary of lat/lon values for addresses with multiple records */
proc freq data=Geocodes_mult noprint;
    table AddrSt*AddrCity*AddrStreet*Lat*Lon*AddrSource / out=MultAddr_freq;
run;
proc sort data=MultAddr_freq; by AddrSt AddrCity AddrStreet Lat Lon AddrSource; run;
data MultAddr_freq2;
    retain count_all count_LN count_Can 0;
    set MultAddr_freq;
    by AddrSt AddrCity AddrStreet Lat Lon;
    count_all = count_all + COUNT;
    if AddrSource = 'LN' then count_LN = count_LN + COUNT;
    if AddrSource = 'Can' then count_Can = count_Can + COUNT;
    if last.Lon then do;
        output;
        count_all=0; count_LN=0; count_Can=0;
        end;
    drop AddrSource COUNT PERCENT;
run;

/* Summarize for each address */
proc sort data=MultAddr_freq2; by AddrSt AddrCity AddrStreet Lat Lon; run;
data MultAddr_summ;
    length AddrSt $2 AddrCity AddrStreet $50;
    retain Flag_Mult 1 /* Flag to indicate that this address appears multiple times */
        Recs_Tot Recs_LN Recs_Can Recs_GeoHave Recs_GeoMiss LatLon_Values 0
        Max_lat Max_lon Min_lat Min_lon .;
    set MultAddr_freq2;
    by AddrSt AddrCity AddrStreet;
    Recs_Tot = Recs_Tot + count_all;
    Recs_LN = Recs_LN + count_LN;
    Recs_Can = Recs_Can + count_Can;
    if (Lat = .) and (Lon = .) then
        Recs_GeoMiss = Recs_GeoMiss + count_all;
    else do;
        Recs_GeoHave = Recs_GeoHave + count_all;
        LatLon_Values = LatLon_Values + 1;
        /* Latitude stats */
        if Max_lat = . then Max_lat = Lat;
        else Max_lat = max(Max_lat, Lat);
        if Min_lat = . then Min_lat = Lat;
        else Min_lat = min(Min_lat, Lat);
        /* Longitude stats */
        if Max_lon = . then Max_lon = Lon;
        else Max_lon = max(Max_lon, Lon);
        if Min_lon = . then Min_lon = Lon;
        else Min_lon = min(Min_lon, Lon);
        end;
    if last.AddrStreet then do;
        if LatLon_Values > 0 then do;
            Delta_DegLat = abs(Max_lat - Min_lat);
            Delta_DegLon = abs(Max_lon - Min_lon);
            Delta_DistKm = geodist(Max_lat,Max_lon,Min_lat,Min_lon);
            end;
        output;
        Recs_Tot=0; Recs_LN=0; Recs_Can=0; Recs_GeoHave=0; Recs_GeoMiss=0; LatLon_Values=0;
        Max_lat=.; Max_lon=.; Min_lat=.; Min_lon=.;
        end;
    label LatLon_Values='Number of geocodes (lat/lon values) for a specific address';
    label Delta_DistKm='Maximim distance between geocodes for a specific address (km)';
    keep AddrSt AddrCity AddrStreet
        Recs_: LatLon_Values Max_: Min_: Delta_: Flag_:;
run;

/* Merge multiple address summary info with geocoded addresses and
    set up distance categories */
proc sort data=Geocodes_all; by AddrSt AddrCity AddrStreet; run;
proc sort data=MultAddr_summ; by AddrSt AddrCity AddrStreet; run;
data Geocodes_all2;
    merge Geocodes_all (in=inGeo)
        MultAddr_summ (in=inMult keep=AddrSt AddrCity AddrStreet
            Flag_Mult Recs_: LatLon_Values Delta_:);
    by AddrSt AddrCity AddrStreet;
    if inGeo;
    if not inMult then do;
        if (HaveLatLon = 'YY') then LatLon_Values = 1;
        else LatLon_Values = 0;
        end;
    if HaveLatLon = 'NN' then Flag_GeoMiss = 1;
    /* Identify addresses with missing geocodes that could be filled in from other records */
    if Flag_GeoMiss and Flag_Mult and (Recs_GeoHave > 0) then Flag_GeoFill = 1;
    /* Add a delta distance category */
    length Delta_DistCat $30;
    if Delta_DistKm = .          then Delta_DistCat = '-: missing (no lat/long pairs)';
    else if Delta_DistKm = 0     then Delta_DistCat = '0: zero (no difference)';
    else if Delta_DistKm < 0.001 then Delta_DistCat = '1: less than 1 meter';
    else if Delta_DistKm < 0.01  then Delta_DistCat = '2: between 1 and 10 meters';
    else if Delta_DistKm < 0.025 then Delta_DistCat = '3: between 10 and 25 meters';
    else if Delta_DistKm < 0.05  then Delta_DistCat = '4: between 25 and 50 meters';
    else if Delta_DistKm < 0.1   then Delta_DistCat = '5: between 50 and 100 meters';
    else if Delta_DistKm < 1     then Delta_DistCat = '6: between 100 and 1000 meters';
    else                              Delta_DistCat = '7: over 1000 meters';
    label Delta_DistCat='Max distances between geocodes for a specific address';
run;


/* Generate PDF report */
title1 "21_GeocodeConsistency";

title2 "Program parameters";
data temp_Parameters;
    length Parameter $25 Value $100;
    Parameter="studyType"; Value="&studyType."; output;
    Parameter="folderName"; Value="&folderName."; output;
run;
proc print data=temp_Parameters;
    id Parameter;
run;

title2 "Geocoding availability and consistency for all address records";
proc freq data=Geocodes_all2;
    table GeocodeLevel*HaveLatLon / list missing;
    table LatLon_Values / list missing;
    table Delta_DistCat / list missing;
run;
ods pdf STARTPAGE=NO;
proc means data=Geocodes_all2 maxdec=4
    min p25 median mean p75 max;
    var Delta_DistKm;
run;
ods pdf STARTPAGE=YES;

title2 "Number of addresses with missing geocodes that could be filled in";
data tempNoGeo;
    set Geocodes_all2;
    if HaveLatLon = 'NN';
    keep HaveLatLon Flag_Mult Flag_GeoFill AddrSource;
run;
proc freq data=tempNoGeo;
    table HaveLatLon*Flag_Mult*Flag_GeoFill / list missing;
    table AddrSource*HaveLatLon*Flag_Mult*Flag_GeoFill / list missing;
run;


ods pdf close;
