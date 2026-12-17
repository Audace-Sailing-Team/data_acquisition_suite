function serial_csv_logger(overrideCfg, configPath)
% SERIAL_CSV_LOGGER Legge righe CSV da porta seriale, aggiorna grafici
% in tempo reale e salva il CSV periodicamente e al termine.
%
% Uso:
%   serial_csv_logger()
%   serial_csv_logger([], "config.json")
%   serial_csv_logger(struct("port","COM3","baudrate",9600))
%
% Nota sugli indici "channels" in plot.plots:
%   Si riferiscono alle colonne DATI ricevute dalla seriale (1 = prima
%   colonna dopo l'eventuale timestamp aggiunto dallo script).

    if nargin < 2 || strlength(string(configPath)) == 0
        configPath = "config.json";
    end
    if nargin < 1 || isempty(overrideCfg)
        overrideCfg = struct();
    end

    cfg = getDefaultConfig();

    % Carica file di configurazione se presente
    if isfile(configPath)
        rawText = fileread(configPath);
        fileCfg = jsondecode(rawText);
        cfg = mergeConfig(cfg, fileCfg);
    elseif strlength(string(configPath)) > 0 && configPath ~= "config.json"
        error("File di configurazione non trovato: %s", configPath);
    end

    % Applica eventuali sovrascritture passate all'avvio (struct piatta o annidata)
    cfg = mergeConfig(cfg, overrideCfg);
    validateConfig(cfg);

    % Stato interno e buffer
    state = struct();
    state.buffer = {};          % Cell array di righe (ogni cella = cell array di stringhe)
    state.firstWriteDone = false;
    state.totalRowsSaved = 0;
    state.sampleCount = 0;
    state.startTic = tic;
    state.lastSaveTic = tic;
    state.lastPlotTic = tic;
    state.stopRequested = false;

    % Gestione intestazione
    headerFields = {};
    if strlength(string(cfg.csv.header)) > 0
        headerFields = splitCsvLine(string(cfg.csv.header), cfg.csv.delimiter);
    end

    % Configurazione grafici in tempo reale
    plotCtx = [];
    if cfg.plot.enabled && ~isempty(cfg.plot.plots)
        plotCtx = initRealtimePlots(cfg.plot, @(src, evt) requestStop());
    end

    % Garantisce salvataggio finale anche con Ctrl+C o errore
    cleanupObj = onCleanup(@() finalizeAndClose(cfg, state, headerFields, plotCtx));

    fprintf("Connessione a %s @ %d baud | Salvataggio ogni %.2fs su '%s' (%s)\n", ...
        cfg.serial.port, cfg.serial.baudrate, cfg.output.saveInterval, ...
        cfg.output.filePath, cfg.output.mode);
    disp("Premi Ctrl+C (o chiudi la finestra dei grafici) per terminare e salvare.");

    % Apertura porta seriale
    sp = serialport(cfg.serial.port, cfg.serial.baudrate, "Timeout", cfg.serial.timeout);
    configureTerminator(sp, cfg.serial.terminator);
    flush(sp);

    % Scrive subito l'intestazione se previsto
    if ~isempty(headerFields)
        state = flushBufferToFile(state, cfg.output.filePath, cfg.csv.delimiter, ...
            headerFields, cfg.output.mode, false);
    end

    try
        while ~state.stopRequested
            % Se la figura è stata chiusa dall'utente, esce pulitamente
            if ~isempty(plotCtx) && ~isvalid(plotCtx.fig)
                break;
            end

            % Legge una riga se disponibile (readline rispetta Timeout)
            rawLine = "";
            try
                rawLine = readline(sp);
            catch readErr
                % Ignora i timeout normali di lettura per controllare i timer
                if ~contains(readErr.identifier, "Timeout") && ~contains(lower(readErr.message), "timeout")
                    rethrow(readErr);
                end
            end

            lineStr = strtrim(string(rawLine));
            if strlength(lineStr) > 0
                dataFields = splitCsvLine(lineStr, cfg.csv.delimiter);
                state.sampleCount = state.sampleCount + 1;

                if cfg.csv.addTimestamp
                    ts = string(datetime("now", "Format", "yyyy-MM-dd'T'HH:mm:ss.SSS"));
                    fullRow = [{ts}, dataFields];
                else
                    fullRow = dataFields;
                end
                state.buffer{end+1, 1} = fullRow; %#ok<AGROW>

                % Aggiorna grafici a frequenza controllata
                if ~isempty(plotCtx) && isvalid(plotCtx.fig) && ...
                        toc(state.lastPlotTic) >= cfg.plot.refreshInterval
                    xVal = computeXValue(cfg.plot.xAxisMode, state.sampleCount, toc(state.startTic));
                    numVals = parseNumericFields(dataFields);
                    updateRealtimePlots(plotCtx, xVal, numVals, cfg.plot.maxPoints);
                    drawnow limitrate;
                    state.lastPlotTic = tic;
                end
            end

            % Salvataggio periodico su disco
            if toc(state.lastSaveTic) >= cfg.output.saveInterval
                pending = numel(state.buffer);
                state = flushBufferToFile(state, cfg.output.filePath, cfg.csv.delimiter, ...
                    headerFields, cfg.output.mode, true);
                state.lastSaveTic = tic;
                fprintf("[%s] Salvataggio periodico: +%d righe (totale salvate: %d)\n", ...
                    datestr(now, "HH:MM:SS"), pending, state.totalRowsSaved);
            end
        end
    catch ex
        if ~strcmp(ex.identifier, "MATLAB:OperationTerminatedByUser")
            warning("Acquisizione interrotta: %s", ex.message);
        end
    end

    % Salvataggio finale gestito anche da onCleanup
    finalizeAndClose(cfg, state, headerFields, plotCtx);

    function requestStop()
        state.stopRequested = true;
    end
end

function cfg = getDefaultConfig()
    cfg = struct();
    cfg.serial = struct( ...
        "port", "/dev/ttyUSB0", ...
        "baudrate", 115200, ...
        "timeout", 1.0, ...
        "terminator", "LF", ...
        "encoding", "UTF-8" ...
    );
    cfg.csv = struct( ...
        "delimiter", ",", ...
        "header", "timestamp,ch1,ch2,ch3", ...
        "addTimestamp", true ...
    );
    cfg.output = struct( ...
        "filePath", "dati_seriale_matlab.csv", ...
        "saveInterval", 5.0, ...
        "mode", "append" ...
    );
    cfg.plot = struct( ...
        "enabled", true, ...
        "xAxisMode", "sample", ...
        "maxPoints", 500, ...
        "refreshInterval", 0.05, ...
        "plots", [ ...
            struct("title", "Canali 1 e 2", "channels", [1, 2], "yLabel", "Valore", "legend", {{"CH1", "CH2"}}), ...
            struct("title", "Canale 3", "channels", [3], "yLabel", "CH3", "legend", {{"CH3"}}) ...
        ] ...
    );
end

function dst = mergeConfig(dst, src)
    if ~isstruct(src), return; end
    fields = fieldnames(src);
    for i = 1:numel(fields)
        f = fields{i};
        val = src.(f);
        % Supporta sia chiavi annidate (es. src.serial.port) sia scorciatoie piatte (es. src.port)
        if isfield(dst, f) && isstruct(dst.(f)) && isstruct(val)
            dst.(f) = mergeConfig(dst.(f), val);
        elseif isfield(dst, f)
            dst.(f) = val;
        else
            % Cerca il campo nelle sotto-sezioni standard
            for sec = ["serial", "csv", "output", "plot"]
                if isfield(dst, sec) && isfield(dst.(sec), f)
                    dst.(sec).(f) = val;
                    break;
                end
            end
        end
    end
end

function validateConfig(cfg)
    if cfg.output.saveInterval <= 0
        error("saveInterval deve essere maggiore di 0.");
    end
    modeStr = lower(string(cfg.output.mode));
    if ~ismember(modeStr, ["append", "overwrite"])
        error("mode deve essere 'append' oppure 'overwrite'.");
    end
    delimStr = char(string(cfg.csv.delimiter));
    if strlength(delimStr) ~= 1
        error("delimiter deve essere un singolo carattere.");
    end
    if cfg.plot.enabled && ~isempty(cfg.plot.plots)
        for k = 1:numel(cfg.plot.plots)
            ch = cfg.plot.plots(k).channels;
            if isempty(ch) || any(ch < 1) || any(mod(ch, 1) ~= 0)
                error("Ogni grafico in plot.plots deve avere 'channels' con interi >= 1.");
            end
        end
    end
end

function fields = splitCsvLine(lineStr, delimiter)
    % Supporta campi delimitati da apici doppi se presenti
    delimChar = char(string(delimiter));
    parts = split(lineStr, delimChar);
    fields = cell(1, numel(parts));
    for i = 1:numel(parts)
        p = strtrim(parts(i));
        if strlength(p) >= 2 && startsWith(p, """") && endsWith(p, """")
            p = extractBetween(p, 2, strlength(p) - 1);
            p = replace(p, """""", """");
        end
        fields{i} = string(p);
    end
end

function numVals = parseNumericFields(dataFields)
    n = numel(dataFields);
    numVals = nan(1, n);
    for i = 1:n
        v = str2double(dataFields{i});
        if ~isnan(v)
            numVals(i) = v;
        end
    end
end

function xVal = computeXValue(modeStr, sampleCount, elapsedSec)
    switch lower(string(modeStr))
        case "elapsed"
            xVal = elapsedSec;
        otherwise
            xVal = double(sampleCount);
    end
end

function plotCtx = initRealtimePlots(plotCfg, onCloseCallback)
    plotsSpec = plotCfg.plots;
    nPlots = numel(plotsSpec);

    fig = figure("Name", "Monitor Seriale Real-Time", "NumberTitle", "off", ...
        "CloseRequestFcn", @(src, evt) closeAndStop(src, evt, onCloseCallback));

    tl = tiledlayout(fig, nPlots, 1, "TileSpacing", "compact", "Padding", "compact");
    if strcmpi(string(plotCfg.xAxisMode), "elapsed")
        xlabel(tl, "Tempo trascorso (s)");
    else
        xlabel(tl, "Campione (#)");
    end

    plotItems = repmat(struct("ax", [], "channels", [], "lines", []), 1, nPlots);

    for k = 1:nPlots
        spec = plotsSpec(k);
        ax = nexttile(tl);
        hold(ax, "on");
        grid(ax, "on");

        if isfield(spec, "title") && strlength(string(spec.title)) > 0
            title(ax, string(spec.title));
        else
            title(ax, sprintf("Grafico %d", k));
        end

        if isfield(spec, "yLabel") && strlength(string(spec.yLabel)) > 0
            ylabel(ax, string(spec.yLabel));
        end

        chList = spec.channels;
        nCh = numel(chList);
        lines = gobjects(1, nCh);

        for j = 1:nCh
            lines(j) = animatedline(ax, "MaximumNumPoints", plotCfg.maxPoints);
        end

        if isfield(spec, "legend") && ~isempty(spec.legend)
            legLabels = cellstr(string(spec.legend));
            if numel(legLabels) == nCh
                legend(ax, lines, legLabels, "Location", "best");
            end
        end

        plotItems(k).ax = ax;
        plotItems(k).channels = chList;
        plotItems(k).lines = lines;
    end

    plotCtx = struct("fig", fig, "items", plotItems);

    function closeAndStop(src, ~, cb)
        cb();
        if isvalid(src)
            delete(src);
        end
    end
end

function updateRealtimePlots(plotCtx, xVal, numVals, maxPoints)
    if ~isvalid(plotCtx.fig)
        return;
    end
    for k = 1:numel(plotCtx.items)
        item = plotCtx.items(k);
        if ~isvalid(item.ax), continue; end
        chList = item.channels;
        for j = 1:numel(chList)
            chIdx = chList(j);
            if chIdx <= numel(numVals) && ~isnan(numVals(chIdx)) && isvalid(item.lines(j))
                addpoints(item.lines(j), xVal, numVals(chIdx));
            end
        end
        if maxPoints > 0
            xlim(item.ax, [max(0, xVal - maxPoints), max(1, xVal)]);
        end
    end
end

function state = flushBufferToFile(state, filePath, delimiter, headerFields, mode, allowFinalUpdate)
    hasPendingRows = ~isempty(state.buffer);
    needHeader = ~isempty(headerFields) && ~state.firstWriteDone;

    if ~hasPendingRows && ~needHeader
        return;
    end

    outPath = string(filePath);
    outDir = fileparts(outPath);
    if strlength(outDir) > 0 && ~isfolder(outDir)
        mkdir(outDir);
    end

    modeLower = lower(string(mode));
    if strcmp(modeLower, "overwrite") && ~state.firstWriteDone
        openMode = "w";
    else
        openMode = "a";
    end

    fileNonEmpty = isfile(outPath) && (dir(outPath).bytes > 0);
    writeHeaderNow = needHeader && (strcmp(openMode, "w") || ~fileNonEmpty);

    fid = fopen(outPath, openMode, "n", "UTF-8");
    if fid == -1
        error("Impossibile aprire il file di output: %s", outPath);
    end
    fileGuard = onCleanup(@() fclose(fid));

    delimChar = char(string(delimiter));

    if writeHeaderNow
        fprintf(fid, "%s\n", formatCsvRow(headerFields, delimChar));
        state.firstWriteDone = true;
    end

    if hasPendingRows
        nRows = numel(state.buffer);
        for r = 1:nRows
            fprintf(fid, "%s\n", formatCsvRow(state.buffer{r}, delimChar));
        end
        if allowFinalUpdate
            state.totalRowsSaved = state.totalRowsSaved + nRows;
        end
        state.buffer = {};
    end
end

function lineOut = formatCsvRow(fieldsCell, delimChar)
    n = numel(fieldsCell);
    formatted = strings(1, n);
    for i = 1:n
        s = string(fieldsCell{i});
        % Quota il campo se contiene separatore, apici o a capo
        if contains(s, delimChar) || contains(s, """") || contains(s, newline)
            s = """" + replace(s, """", """""") + """";
        end
        formatted(i) = s;
    end
    lineOut = strjoin(formatted, string(delimChar));
end

function finalizeAndClose(cfg, state, headerFields, plotCtx)
    persistent alreadyFinalized;
    if isempty(alreadyFinalized), alreadyFinalized = false; end
    if alreadyFinalized, return; end

    pending = numel(state.buffer);
    try
        if pending > 0 || (~isempty(headerFields) && ~state.firstWriteDone)
            state = flushBufferToFile(state, cfg.output.filePath, cfg.csv.delimiter, ...
                headerFields, cfg.output.mode, true);
            fprintf("\nSalvataggio finale completato: +%d righe in '%s' (totale salvate: %d).\n", ...
                pending, cfg.output.filePath, state.totalRowsSaved);
        else
            fprintf("\nNessuna riga residua da salvare (totale salvate: %d).\n", state.totalRowsSaved);
        end
    catch ex
        warning("Errore durante il salvataggio finale: %s", ex.message);
    end

    alreadyFinalized = true;
end