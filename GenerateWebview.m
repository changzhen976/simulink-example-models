function GenerateWebview(targetRef)
% GenerateWebview.m
% Automatically export all git-tracked Simulink models (.slx) in the
% current repository to web views under <gitroot>/WebView/<version>/
%
% Additionally, for each model, export calibration parameters (标定量)
% from the corresponding .sldd data dictionary files to a CSV file
% containing: variable name, data type, value, and description (comment).
%
% Usage:
%   GenerateWebview               % Export the tag on HEAD (error if none)
%   GenerateWebview('V0.0.1')     % Export the tag 'V0.0.1'
%
% Only tags are supported.  The export always runs from a temporary git
% worktree pinned to the tag, so the exported content is an exact snapshot
% of the tagged revision (uncommitted changes are ignored).
%
% After the web view export, gen_model_path_csv.py is invoked (from the
% ORIGINAL repository, not the worktree) to generate the per-version
% path/URL CSV automatically.
%
% Version folder naming logic:
%   Always the tag name (e.g. V0.0.1).

% =========================================================================
%   Resolve original repository root (where WebView/ output lives)
% =========================================================================
[status, origGitRoot] = system('git rev-parse --show-toplevel');
if status ~= 0
    error('Git root not found. Make sure git is installed and you are inside a repository.');
end
origGitRoot = strtrim(origGitRoot);

% =========================================================================
%   Parse optional targetRef argument (tags only)
% =========================================================================
if nargin < 1
    % --- No argument: require HEAD to carry a tag ---
    [~, headTagOut] = system('git tag --points-at HEAD');
    headTagOut = strtrim(headTagOut);
    if isempty(headTagOut)
        error(sprintf(['HEAD has no tag.  Tag the current commit first, e.g.:\n' ...
            '    git tag -a V0.0.2 -m "release V0.0.2"\n' ...
            'or pass an existing tag explicitly: GenerateWebview(''V0.0.2'')']));
    end
    headTagLines = strsplit(headTagOut, newline);
    targetRef = strtrim(headTagLines{1});
    fprintf('No argument given: using tag ''%s'' found on HEAD.\n\n', targetRef);
end

% --- Validate the target reference ---
[vfyStatus, targetHash] = system(['git rev-parse --verify "', targetRef, '"']);
if vfyStatus ~= 0
    error('Invalid git reference: ''%s''.  Only tags are supported.', targetRef);
end
targetHash = strtrim(targetHash);

% --- The resolved commit must carry a tag (reject branches / bare hashes) ---
[~, tagOutput] = system(sprintf('git tag --points-at "%s"', targetHash));
tagOutput = strtrim(tagOutput);
if isempty(tagOutput)
    error(['Reference ''%s'' does not point to a tagged commit.  ' ...
           'Only tags are supported.  Create one with: git tag -a <name>'], ...
          targetRef);
end
tagLines = strsplit(tagOutput, newline);
folderName = strtrim(tagLines{1});

% =========================================================================
%   Create temporary worktree for the tag snapshot
% =========================================================================
tempSuffix = [datestr(now, 'yyyymmdd_HHMMSS'), '_', targetHash(1:7)];
worktreePath = fullfile(tempdir, ['webview_export_', tempSuffix]);
[wtStatus, wtMsg] = system(sprintf('git worktree add --detach "%s" "%s"', ...
    worktreePath, targetRef));
if wtStatus ~= 0
    error('Failed to create git worktree at ''%s'': %s', worktreePath, strtrim(wtMsg));
end

% --- Register clean-up of the temporary worktree ---
cleanupWorktree = onCleanup(@() removeWorktree(worktreePath));

% The working git root for this export is the temporary worktree
gitRoot = worktreePath;

fprintf('=== Exporting tag: %s ===\n', targetRef);
fprintf('  Commit:  %s\n', targetHash);
fprintf('  Worktree: %s\n', worktreePath);
fprintf('  Output:   %s\\%s\\\n\n', origGitRoot, folderName);

% =========================================================================
%   From here onward, all file operations happen under gitRoot.
%   Output always lands in origGitRoot/WebView/<folderName>/
% =========================================================================

% --- Create output directories (always in the original repo) ---
webviewRoot = fullfile(origGitRoot, 'WebView');
if ~exist(webviewRoot, 'dir')
    mkdir(webviewRoot);
end

targetFolder = fullfile(webviewRoot, folderName);
if ~exist(targetFolder, 'dir')
    mkdir(targetFolder);
end

% --- Save original working directory and switch to git root ---
origDir = pwd;
cleanupObj = onCleanup(@() cd(origDir));
cd(gitRoot);

% --- Get list of .slx files ---
% Strategy: union of git-tracked + untracked-but-not-ignored, so the
% script works even before the initial commit (relies on .gitignore to
% exclude slprj/, *.slxc, *_ert_rtw/, etc.). Library models under any
% /lib/ folder are excluded.
[~, trackedOut] = system('git ls-files "*.slx"');
[~, othersOut]  = system('git ls-files --others --exclude-standard "*.slx"');
slxCombined = strtrim([trackedOut, newline, othersOut]);
slxLines = strsplit(slxCombined, newline);
slxLines = slxLines(~cellfun(@isempty, slxLines));

% Exclude library models under any /lib/ folder
isLib = cellfun(@(p) ~isempty(regexp(lower(p), '(^|/)lib/', 'once')), slxLines);
slxLines = slxLines(~isLib);

if isempty(slxLines)
    error('No .slx files found (neither git-tracked nor untracked-non-ignored).');
end

% --- Get list of .sldd files (same dual strategy) ---
[~, trSldd]  = system('git ls-files "*.sldd"');
[~, othSldd] = system('git ls-files --others --exclude-standard "*.sldd"');
slddLines = strsplit(strtrim([trSldd, newline, othSldd]), newline);
slddLines = slddLines(~cellfun(@isempty, slddLines));

fprintf('Exporting %d model(s) to:\n  %s\n  (tracked + untracked, excluding /lib/ libraries)\n\n', ...
        length(slxLines), targetFolder);

% --- Export each model ---
for i = 1:length(slxLines)
    slxPath = slxLines{i};
    [~, modelName, ~] = fileparts(slxPath);

    fprintf('[%d/%d] Exporting ''%s'' ... ', i, length(slxLines), modelName);

    % If the model is already loaded (e.g. cached from current workspace),
    % force-close it so we load the correct revision from the worktree.
    if bdIsLoaded(modelName)
        close_system(modelName, 0);
    end

    % Load the model from the worktree / git root using absolute path
    absSlxPath = fullfile(gitRoot, slxPath);
    try
        load_system(absSlxPath);
    catch ME
        warning('Failed to load %s: %s', slxPath, ME.message);
        fprintf(2, 'SKIPPED (load error)\n');
        continue;
    end

    % Export web view (zip only, no unzipped folder)
    try
        slwebview(modelName, ...
            'PackageFolder', targetFolder, ...
            'ViewFile', 'off', ...
            'PackagingType', 'zipped');
        fprintf('DONE\n');
    catch ME
        warning('Failed to export web view for %s: %s', modelName, ME.message);
        fprintf(2, 'FAILED\n');
    end

    % Close the model without saving
    close_system(modelName, 0);

    % --- Export SLDD calibration parameters to CSV ---
    [slxFolder, slxBaseName, ~] = fileparts(slxPath);

    % Find all .sldd files in the same directory as the model
    matchingSldds = {};
    for j = 1:length(slddLines)
        [slddFolder, ~, ~] = fileparts(slddLines{j});
        if strcmp(slddFolder, slxFolder)
            matchingSldds{end+1} = slddLines{j}; %#ok<AGROW>
        end
    end

    if ~isempty(matchingSldds)
        fprintf('  Exporting parameters from %d .sldd file(s) ... ', length(matchingSldds));
        try
            exportSlddParameters(matchingSldds, targetFolder, slxBaseName, gitRoot);
            fprintf('DONE\n');
        catch ME
            warning('Failed to export sldd parameters for %s: %s', modelName, ME.message);
            fprintf(2, 'FAILED\n');
        end
    else
        fprintf(2, '  No .sldd file found for model ''%s''\n', modelName);
    end
end

fprintf('\nAll models processed. Output folder: %s\n', targetFolder);

% =========================================================================
%   Generate the path/URL CSV via gen_model_path_csv.py (best-effort)
%   NOTE: use the copy in the ORIGINAL repository (not the worktree), so
%   the latest script version runs even when the tag snapshot is older.
% =========================================================================
csvScript = fullfile(origGitRoot, 'gen_model_path_csv.py');
if exist(csvScript, 'file') == 2
    csvOutDir = fullfile(webviewRoot, 'webview_links');
    csvCmd = sprintf('python "%s" --tag "%s" --webview-root "%s" --out "%s"', ...
        csvScript, folderName, webviewRoot, csvOutDir);
    fprintf('\n=== Generating path/URL CSV ===\n  %s\n\n', csvCmd);
    [csvStatus, csvMsg] = system(csvCmd);
    if csvStatus ~= 0
        warning('CSV generation failed (exit code %d):\n%s', csvStatus, csvMsg);
    end
else
    warning('gen_model_path_csv.py not found at %s; CSV skipped.', csvScript);
end

end  % <<< main function end

% =========================================================================
%   Helper function: removeWorktree
%   Removes a git worktree and deletes the directory.
% =========================================================================
function removeWorktree(wtPath)
    % Try to prune the worktree from git, then clean up the directory
    [~, ~] = system(sprintf('git worktree remove "%s" --force', wtPath));
    % If the directory still exists (e.g. git cleanup failed), force-delete it
    if exist(wtPath, 'dir')
        [~, ~] = rmdir(wtPath, 's');
    end
end

% =========================================================================
%   Helper function: scanSectionForParameters
%   Scans a dictionary section for Simulink.Parameter entries and
%   appends their properties to allParams.
% =========================================================================
function allParams = scanSectionForParameters(ddSec, allParams, slddFileName)
    try
        entries = find(ddSec);
    catch
        return;
    end

    for i = 1:length(entries)
        entry = entries(i);

        % Only process Simulink.Parameter entries
        try
            entryObj = getValue(entry);
        catch
            continue;
        end
        if ~isa(entryObj, 'Simulink.Parameter')
            continue;
        end

        % Only export entries whose data source matches this SLDD file
        % (skip entries inherited from referenced/base dictionaries)
        try
            entrySrc = entry.DataSource;
            [~, entrySrcName, entrySrcExt] = fileparts(entrySrc);
            [~, slddBase, slddExt] = fileparts(slddFileName);
            if ~strcmpi([entrySrcName, entrySrcExt], [slddBase, slddExt])
                continue;
            end
        catch
            % If we can't determine DataSource, include the entry
        end

        % Extract parameter properties
        row = extractParameterRow(entry, entryObj);
        allParams = [allParams; row]; %#ok<AGROW>
    end
end

% =========================================================================
%   Helper function: extractParameterRow
%   Extracts Variable Name, DataType, Value, and Description from
%   a Simulink data dictionary entry and its resolved object.
% =========================================================================
function row = extractParameterRow(entry, entryObj)
    % Variable Name
    varName = entry.Name;

    % Data Type
    try
        dataType = entryObj.DataType;
    catch
        dataType = 'unknown';
    end

    % Value: convert to a string-friendly format
    try
        val = entryObj.Value;
        if isempty(val)
            valStr = '';
        elseif isnumeric(val)
            if isscalar(val)
                valStr = num2str(val, 16);
            elseif numel(val) <= 100
                % Use mat2str to produce full array representation, e.g. [0 1 2 5;1 2 3 5]
                valStr = mat2str(val);
            else
                % For very large arrays, truncate to first 100 elements + dimension info
                dims = size(val);
                dimStr = strjoin(cellstr(num2str(dims(:))), 'x');
                valStr = ['[', dimStr, ' numeric (too large to display)]'];
            end
        elseif islogical(val)
            if val
                valStr = 'true';
            else
                valStr = 'false';
            end
        elseif isstring(val) || ischar(val)
            valStr = char(val);
        else
            valStr = class(val);
        end
    catch
        valStr = '<error reading value>';
    end

    % Description / Comment
    try
        desc = entryObj.Description;
        if isempty(desc)
            desc = '';
        end
    catch
        desc = '';
    end

    row = {varName, dataType, valStr, desc};
end

% =========================================================================
%   Helper function: exportSlddParameters
%   Exports all Simulink.Parameter entries from the given .sldd files
%   to a single CSV file.
% =========================================================================
function exportSlddParameters(slddPaths, outputFolder, modelBaseName, gitRoot)
    % slddPaths    - cell array of .sldd file paths (relative to git root)
    % outputFolder  - destination folder for the CSV
    % modelBaseName - base name of the model, used for CSV file naming
    % gitRoot       - root of the git worktree (for absolute path resolution)

    % Collect all parameter data
    allParams = {};

    % Dictionary sections to scan for Simulink.Parameter entries
    sectionNames = {'Design Data', 'Configurations', 'Other Data'};

    for i = 1:length(slddPaths)
        slddPath = slddPaths{i};
        % Use absolute path to ensure we load the worktree copy
        % (not a cached handle from the current workspace)
        absSlddPath = fullfile(gitRoot, slddPath);

        if exist(absSlddPath, 'file') ~= 2
            warning('SLDD file not found: %s', absSlddPath);
            continue;
        end

        % Open the data dictionary using absolute path
        try
            ddObj = Simulink.data.dictionary.open(absSlddPath);
            cleanupDD = onCleanup(@() closeAndDiscard(ddObj)); %#ok<NASGU>
        catch ME
            warning('Failed to open data dictionary %s: %s', slddPath, ME.message);
            continue;
        end

        % Scan each relevant section for Simulink.Parameter entries
        for s = 1:length(sectionNames)
            try
                sect = getSection(ddObj, sectionNames{s});
                allParams = scanSectionForParameters(sect, allParams, slddPath);
            catch
                % Section may not exist or may be empty; skip silently
            end
        end

        % onCleanup (cleanupDD) will automatically close the dictionary
        % when it goes out of scope at the next loop iteration or function exit.
        % Do NOT manually call close/clear here — it would trigger a
        % double-close exception that corrupts the outer cd(origDir) cleanup.
    end

    % Write CSV file
    csvPath = fullfile(outputFolder, [modelBaseName, '_parameters.csv']);
    fid = fopen(csvPath, 'w', 'n', 'UTF-8');
    if fid == -1
        error('Failed to create CSV file: %s', csvPath);
    end
    cleanupFid = onCleanup(@() fclose(fid));

    % Write header
    fprintf(fid, 'Variable Name,Data Type,Value,Comment\n');

    % Write data rows (escape commas, quotes, and newlines in cell values)
    for i = 1:size(allParams, 1)
        for col = 1:4
            cellVal = allParams{i, col};
            % If value contains comma, quote, or newline, wrap in quotes
            % and escape internal quotes
            if contains(cellVal, {',', '"', newline})
                cellVal = strrep(cellVal, '"', '""');
                cellVal = ['"', cellVal, '"'];
            end
            fprintf(fid, '%s', cellVal);
            if col < 4
                fprintf(fid, ',');
            end
        end
        fprintf(fid, newline);
    end

    fprintf('Exported %d parameter(s) to %s\n', size(allParams, 1), csvPath);
end

% =========================================================================
%   Helper function: closeAndDiscard
%   Close a Simulink data dictionary without saving changes.
% =========================================================================
function closeAndDiscard(ddObj)
    try
        ddObj.close();
    catch
        % Silently ignore close errors
    end
end