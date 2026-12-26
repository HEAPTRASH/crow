/*******************************************************************************

    uBlock Origin Lite - a comprehensive, MV3-compliant content blocker
    Copyright (C) 2014-present Raymond Hill

    This program is free software: you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation, either version 3 of the License, or
    (at your option) any later version.

    This program is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.

    You should have received a copy of the GNU General Public License
    along with this program.  If not, see {http://www.gnu.org/licenses/}.

    Home: https://github.com/gorhill/uBlock

*/

// ruleset: stevoisiak-ai

// Important!
// Isolate from global scope

// Start of local scope
(function uBOL_scriptlets($SECRET_ID$) {

/******************************************************************************/

const scriptletGlobals = self[$SECRET_ID$];

if ( scriptletGlobals.origins.length === 0 ) { return; }

/******************************************************************************/

const $hasHostnames$ = true;
const $hasEntities$ = true;
const $hasAncestors$ = false;
const $hasRegexes$ = false;

/******************************************************************************/

const todo = new Set();

if ( $hasHostnames$ ) {
    const scriptletHostnames = /* 18 */ ["github.com","www.amazon.*","www.bing.com","www.google.*","m.youtube.com","www.pixiv.net","www.yahoo.com","thenewstack.io","www.amazon.com","www.tiktok.com","docs.docker.com","www.redgifs.com","www.youtube.com","search.yahoo.com","www.pinterest.com","www.deviantart.com","support.microsoft.com","talent.performyard.com"];
    const collectArglistRefIndices = (out, hn, r) => {
        let l = 0, i = 0, d = 0;
        let candidate = '';
        while ( l < r ) {
            i = l + r >>> 1;
            candidate = scriptletHostnames[i];
            d = hn.length - candidate.length;
            if ( d === 0 ) {
                if ( hn === candidate ) {
                    out.add(i); break;
                }
                d = hn < candidate ? -1 : 1;
            }
            if ( d < 0 ) {
                r = i;
            } else {
                l = i + 1;
            }
        }
        return i + 1;
    };
    const indicesFromHostname = (out, hnDetails, suffix = '') => {
        if ( hnDetails.hns.length === 0 ) { return; }
        let r = scriptletHostnames.length;
        for ( const hn of hnDetails.hns ) {
            r = collectArglistRefIndices(out, `${hn}${suffix}`, r);
        }
        if ( $hasEntities$ ) {
            let r = scriptletHostnames.length;
            for ( const en of hnDetails.ens ) {
                r = collectArglistRefIndices(out, `${en}${suffix}`, r);
            }
        }
    };
    const todoIndices = new Set();
    indicesFromHostname(todoIndices, scriptletGlobals.origins[0]);
    if ( $hasAncestors$ ) {
        for ( const entry of scriptletGlobals.origins ) {
            if ( entry.i === 0 ) { continue; }
            indicesFromHostname(todoIndices, entry, '>>');
        }
    }
    // Collect arglist references
    if ( todoIndices.size ) {
        const arglistRefs = /* 18 */ ["8,9","1","4","10,11,12,13","39,41,42,43,44,45","16,17,18,19,20,21","26","23","2,3","24,25","7","46","28,29,30,31,32,33,34,35,36,37,38,39,40","27","15","5,6","14","22"];
        for ( const i of todoIndices ) {
            for ( const ref of JSON.parse(`[${arglistRefs[i]}]`) ) {
                todo.add(ref);
            }
        }
    }
}

if ( $hasRegexes$ ) {
    const scriptletFromRegexes = /* 0 */ [];
    const { hns, path } = scriptletGlobals.origins[0];
    for ( let i = 0, n = scriptletFromRegexes.length; i < n; i += 2 ) {
        const { needle, hn, pn } = scriptletFromRegexes[i+0];
        let rehn, repn;
        for ( const target of hns ) {
            if ( target.includes(needle) === false ) { continue; }
            if ( rehn === undefined ) { rehn = new RegExp(hn); }
            if ( rehn.test(target) === false ) { continue; }
            if ( pn && path ) {
                if ( repn === undefined ) { repn = new RegExp(pn); }
                if ( repn.test(path) === false ) { continue; }
            }
            for ( const ref of JSON.parse(`[${scriptletFromRegexes[i+1]}]`) ) {
                todo.add(ref);
            }
        }
    }
}

// Execute scriptlets
if ( todo.size && todo.has(0) === false ) {
    const arglists = /* 47 */ ["","3,0,1,2,3","8,4","8,5","46,6,2,7","8,8","8,9","18,10,11","31,12,2,13","31,14","8,15","8,16","8,17","18,10,18","8,19","7,20","31,21,2,22","8,23","31,24,2,22","8,25","31,26,2,22","8,27","2,28,1,2,29","18,10,30","2,31,1,2,32","31,33,2,34","31,35,2,36","31,37,2,36","11,38,39","11,40,39","11,41,39","11,42,39","11,43,39","11,44,39","8,45","46,45,2,46","31,45,2,46","8,47","8,48","8,49","8,50","8,51","8,52","8,53","8,54","8,55","8,56"];
    const args = /* 57 */ ["suggestions.[-].widgetId","","propsToMatch","/suggestions","$.suggestions[?@.text==\"Ask Alexa a question\"]","$.suggestions[?@.text==\"Compare products with Alexa\"]","$.s[?@.t==\"AI\"]","/AS/Suggestions","v2:$.currentPageData;$['@@entities'].deviation[?@.isAiGenerated==true]","v2:$..deviations[?@.isAiGenerated==true]","placeholder","#home-query","$.results[?@.action.path==\"/copilot\"]","/command_palette/jump_to_page_navigation","$.suggestions[?@.login==\"Copilot\"]","$..[?@.zp.udm==\"50\"]","$..[?@[?@.zf==86]]","$..[?@[?@.zf==112]]","textarea[enterkeyhint=\"search\"][placeholder=\"Ask Google\"]","$.ad[?@.overrideContentSelector==\"#c-uhf-nav-cta\"][?@.campaignId==\"cmmd71pygu7\"]","resource_response.data.results.[-].gen_ai_topics","v2:$..['body','data','illust','illusts','novel','novels','novelSeries','permanent','pickup','recent','userIllusts','works','zengoIdWorks'][?@.aiType==2]","/ajax/","v2:$..['data','illust','novel'][?@.aiType==2]","v2:$.body.content.thumbnails[?@.aiType==2]","v2:$.street.latest.data.thumbnails[?@.aiType==2]","v2:$.body.contents[?@.thumbnails.*.aiType==2]","v2:$.street.forYou.contents[?@.thumbnails.*.aiType==2]","*","/v1/ai/",".search-input[placeholder=\"This is AI-powered search. Type a prompt.\"]","itemList.[-].aigcLabelType itemList.[-].moderationAigcLabelType","/item_list","$.itemList.[?.ad_info][?.author.uniqueId==\"lovart_ai\"]","/api/recommend/item_list/","v2:$.r[?@.m==89]","/sugg/gossip/gossip-us-fastbreak","$.r[?@.fd.pt==\"1\"]","ytcfg.data_.EXPERIMENT_FLAGS.enable_ai_mode_searchbox_entrypoint","false","ytcfg.data_.EXPERIMENT_FLAGS.enable_ai_searchbox_ux","ytcfg.data_.EXPERIMENT_FLAGS.enable_ai_mode_suggest_client","ytcfg.data_.EXPERIMENT_FLAGS.enable_ai_suggest_web","ytcfg.data_.EXPERIMENT_FLAGS.enable_ai_searchbox_client_changes","ytcfg.data_.EXPERIMENT_FLAGS.enable_ai_search_web_m0_fixes","v2:$..adaptiveFormats[?@.audioTrack.isAutoDubbed]","/youtubei","v2:$..paygatedQualitiesMetadata.qualityDetails[?@.key==\"1080p\"];$..adaptiveFormats[?@.qualityLabel==\"1080p\"]","v2:$..paygatedQualitiesMetadata.qualityDetails[?@.key==\"720p\"];$..adaptiveFormats[?@.qualityLabel==\"720p\"]","$..[?@.playerBar.multiMarkersPlayerBarRenderer.visibleOnLoad.key==\"AUTO_CHAPTERS\"]","$..[?@.panelIdentifier==\"engagement-panel-macro-markers-auto-chapters\"].content","$..[?@.panelIdentifier==\"engagement-panel-macro-markers-auto-chapters\"]","$..[?@.horizontalCardListRenderer.header.richListHeaderRenderer.navigationButton.buttonRenderer.command.commandExecutorCommand.commands[2].engagementPanelHeaderShowNavigationButtonCommand.targetId==\"engagement-panel-macro-markers-auto-chapters\"]","$..[?@.horizontalCardListRenderer.header.richListHeaderRenderer.navigationButton.buttonRenderer.command.commandExecutorCommand.commands[0].updateEngagementPanelContentCommand.contentSourcePanelIdentifier.tag==\"engagement-panel-macro-markers-auto-chapters\"]","$..carouselTitles[?@.carouselTitleViewModel.teaserType==\"WATCH_UI_TEASER_TYPE_CONVERSATIONAL_BOT\"]","$..carouselItems[?@.carouselItemViewModel.teaserType==\"WATCH_UI_TEASER_TYPE_CONVERSATIONAL_BOT\"]","$.gifs[?@.tags[?@==\"Ai Generated\"]]"];
    const { functionRefs } = scriptletGlobals;
    for ( const ref of todo ) {
        if ( ref < 0 ) { continue; }
        if ( todo.has(~ref) ) { continue; }
        const arglist = JSON.parse(`[${arglists[ref]}]`);
        const fn = functionRefs[arglist[0]];
        try { fn(...arglist.slice(1).map(a => args[a])); }
        catch { }
    }
}

/******************************************************************************/

// End of local scope
})("e0f2eae4-d8e3-4584-98d4-c8cbed04882a");

void 0;
