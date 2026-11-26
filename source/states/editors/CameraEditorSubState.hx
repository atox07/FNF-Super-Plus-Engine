package states.editors;

import backend.CameraCue;
import backend.CameraCue.CameraValues;
import backend.Song.SwagSong;
import flixel.FlxSubState;
import haxe.Json;
import openfl.geom.Rectangle;
import states.editors.content.CameraEditorScene;
import states.editors.content.CameraEditorScene.CameraEditorClip;

private typedef CameraEditorSnapshot = {var clips:Array<CameraEditorClip>; var layers:Int;}
private typedef CameraMoveStart = {var clip:CameraEditorClip; var time:Float; var layer:Int;}

class CameraEditorSubState extends FlxSubState
{
	static inline var LANE_HEIGHT = 28;
	static inline var TRACK_X = 92;
	static inline var HEADER = 42;
	static inline var RULER = 32;
	static inline var FOOTER = 23;

	final song:SwagSong;
	final sections:Array<Float>;
	final playSong:Bool->Void;
	final onFinish:(Array<Dynamic>, Float)->Void;
	final legacy:Array<CameraEditorClip> = [];
	final original:Array<{time:Float, order:Int, data:Array<Dynamic>}> = [];
	final undoStack:Array<CameraEditorSnapshot> = [];
	final redoStack:Array<CameraEditorSnapshot> = [];

	var scene:CameraEditorScene;
	var stageCamera:FlxCamera;
	var uiCamera:FlxCamera;
	var ui:FlxSpriteGroup;
	var overlay:FlxSprite;
	var timeline:FlxSprite;
	var labels:FlxSpriteGroup;
	var panel:FlxSpriteGroup;
	var focusOnly:FlxSpriteGroup;
	var zoomOnly:FlxSpriteGroup;
	var addMenu:FlxSpriteGroup;
	var menuTime:Float;
	var menuLayer:Int;
	var playButton:PsychUIButton;
	var clock:FlxText;
	var selectedLabel:FlxText;
	var timelineZoomLabel:FlxText;
	var layerButton:PsychUIButton;
	var timeZoom:PsychUISlider;
	var eventZoom:PsychUISlider;
	var zoomUndo:CameraEditorSnapshot;
	var properties:Array<CameraEditorClip->Void> = [];
	final numberInputs:Array<{input:PsychUINumericStepper, group:FlxSpriteGroup}> = [];
	var overlayRect:Rectangle = new Rectangle();
	var rulerLabels:Array<FlxText> = [];
	var laneLabels:Array<FlxText> = [];

	var clips:Array<CameraEditorClip> = [];
	var selection:Array<CameraEditorClip> = [];
	var clipboard:Array<CameraEditorClip> = [];
	var layerCount = 1;
	var firstLayer = 0;
	var order = 0;
	var selectionDirty = true;
	var sceneDirty = true;
	var timelineDirty = true;

	var playhead:Float;
	var songLength:Float;
	var origin:Float = 0;
	var magnification:Float = 1;
	var timelineTop:Int;
	var viewportWidth:Int;
	var snap:Bool = true;
	var relative:Bool = false;
	var widescreen:Bool = false;
	var darkness:Float = 0.66;
	var lastFrameKey:String;
	var viewX:Float;
	var viewY:Float;
	var viewZoom:Float = 0.48;
	var drag:String = '';
	var dragX:Float;
	var dragY:Float;
	var panX:Float;
	var panY:Float;
	var moveStart:Array<CameraMoveStart>;
	var pendingUndo:CameraEditorSnapshot;
	var resizeClip:CameraEditorClip;
	var resizeEnd:Float;
	var lastAnimationTime:Float = -1;
	var initialSnapshot:String;
	var music:FlxSound;
	var savedComplete:Void->Void;
	var audioEnded:Bool = false;
	var didFinish:Bool = false;
	var hadTextFocus:Bool = false;

	public function new(song:SwagSong, sections:Array<Float>, playSong:Bool->Void, onFinish:(Array<Dynamic>, Float)->Void)
	{
		super(FlxColor.TRANSPARENT);
		this.song = song;
		this.sections = sections;
		this.playSong = playSong;
		this.onFinish = onFinish;
	}

	override function create()
	{
		super.create();
		viewportWidth = FlxG.width - 242;
		timelineTop = FlxG.height - 225;
		songLength = Math.max(1, FlxG.sound.music.length - 1);
		playhead = FlxMath.bound(FlxG.sound.music.time, 0, songLength);
		loadEvents();

		stageCamera = new FlxCamera(0, HEADER, viewportWidth, timelineTop - HEADER);
		stageCamera.bgColor = 0xFF243047;
		FlxG.cameras.add(stageCamera, false);
		uiCamera = new FlxCamera(0, 0, FlxG.width, FlxG.height, 1);
		uiCamera.bgColor = FlxColor.TRANSPARENT;
		FlxG.cameras.add(uiCamera, false);
		FlxG.mouse.visible = true;
		ui = new FlxSpriteGroup();
		ui.cameras = [uiCamera];
		add(ui);

		try
		{
			scene = new CameraEditorScene(song, sections);
		}
		catch (error:Dynamic)
		{
			FlxG.log.error('Camera Editor could not load stage preview: $error');
			addUI(text(20, 70, FlxG.width - 40, 'Could not load the stage preview. See the log for details.', 18));
			button(20, 112, 112, 'Back to Chart', () -> finish(false));
			return;
		}
		music = FlxG.sound.music;
		savedComplete = music.onComplete;
		music.onComplete = () -> audioEnded = true;
		scene.sprites.cameras = [stageCamera];
		insert(0, scene.sprites);
		viewX = scene.initialCenter.x;
		viewY = scene.initialCenter.y;
		centerTimeline(playhead);

		overlay = canvas();
		timeline = canvas();
		labels = new FlxSpriteGroup();
		for (_ in 0...48)
		{
			var label = new FlxText(0, 0, 65, '', 10);
			addUI(label, labels);
			rulerLabels.push(label);
		}
		for (_ in 0...Std.int(FlxG.height / LANE_HEIGHT))
		{
			var label = new FlxText(8, 0, TRACK_X - 12, '', 11);
			addUI(label, labels);
			laneLabels.push(label);
		}
		addUI(labels);

		makeToolbar();
		makeProperties();
		makeAddMenu();
		PsychUIInputText.focusOn = null;
		ClientPrefs.toggleVolumeKeys(false);
		initialSnapshot = Json.stringify(clips);
		refresh();
	}

	function loadEvents()
	{
		for (group in song.events)
		{
			if (group == null || group[1] == null)
				continue;
			var time:Float = group[0];
			var events:Array<Array<Dynamic>> = group[1];
			for (data in events)
			{
				if (data == null || data.length == 0)
					continue;
				var name:String = data[0];
				if (name == CameraCue.FOCUS || name == CameraCue.ZOOM)
				{
					var layer = Std.parseInt(Std.string(data[2])) ?? 0;
					layer = Std.int(FlxMath.bound(layer, 0, 999));
					layerCount = Std.int(Math.max(layerCount, layer + 1));
					clips.push({time: time, name: name, value: CameraCue.read(name, Std.string(data[1])), layer: layer, order: order++});
					continue;
				}

				original.push({time: time, order: order, data: data.copy()});
				if (name == 'Camera Follow Pos')
				{
					var value = CameraCue.defaults(CameraCue.FOCUS);
					var x = Std.parseFloat(Std.string(data[1]));
					var y = Std.parseFloat(Std.string(data[2]));
					value.target = Math.isFinite(x) || Math.isFinite(y) ? 'Position' : 'Section';
					value.x = Math.isFinite(x) ? x : 0;
					value.y = Math.isFinite(y) ? y : 0;
					legacy.push({time: time, name: 'Camera Follow Pos', value: value, layer: 0, order: order});
				}
				order++;
			}
		}
	}

	function makeToolbar()
	{
		addUI(rect(0, 0, FlxG.width, HEADER, 0xFF182237));
		addUI(text(12, 9, 153, 'Camera Editor', 18));
		playButton = button(165, 8, 70, 'Play', togglePlayback);
		clock = text(245, 10, 188, '', 14);
		addUI(clock);

		var snapBox = new PsychUICheckBox(425, 13, 'Snap', 47);
		snapBox.checked = snap;
		snapBox.onClick = () -> snap = snapBox.checked;
		addUI(snapBox);
		var relativeBox = new PsychUICheckBox(490, 13, 'Relative view', 84);
		relativeBox.onClick = () -> relative = relativeBox.checked;
		addUI(relativeBox);
		addUI(text(600, 12, 89, 'Passepartout', 11));
		var maskSlider = new PsychUISlider(688, 18, v -> darkness = v, darkness, 0, 1, 80);
		maskSlider.minText.visible = maskSlider.maxText.visible = maskSlider.valueText.visible = false;
		addUI(maskSlider);
		var wideBox = new PsychUICheckBox(792, 13, '20:9 bounds', 88);
		wideBox.onClick = () -> widescreen = wideBox.checked;
		addUI(wideBox);

		button(FlxG.width - 164, 8, 66, 'Cancel', () -> finish(false));
		var apply = button(FlxG.width - 92, 8, 82, 'Apply', () -> finish(true));
		apply.normalStyle = {bgColor: 0xFF586ADF, textColor: FlxColor.WHITE, bgAlpha: 1};

		layerButton = button(8, timelineTop + 4, TRACK_X - 16, '+ Layer', function()
		{
			if (layerCount >= 1000)
				return;
			remember();
			layerCount++;
			scrollLayers(layerCount);
		});
		timelineZoomLabel = text(FlxG.width - 184, timelineTop + 1, 62, 'Scale', 11);
		addUI(timelineZoomLabel);
		timeZoom = new PsychUISlider(FlxG.width - 120, timelineTop + 8, v -> zoomTimeline(v, TRACK_X + trackWidth() / 2), 1, 1, 64, 105);
		timeZoom.decimals = 0;
		timeZoom.minText.visible = timeZoom.maxText.visible = timeZoom.valueText.visible = false;
		addUI(timeZoom);
		addUI(text(24, FlxG.height - 20, 93, 'Focus Camera', 11));
		addUI(text(130, FlxG.height - 20, 93, 'Zoom Camera', 11));
	}

	function makeProperties()
	{
		var x = viewportWidth + 12;
		addUI(text(x, 297, 220, 'Right-click a lane to place an event.\nDrag a clip to move it or its edge to resize.\n\nSpace  Play / pause\nCtrl + Z / Y  Undo / redo\nCtrl + C / V  Copy / paste\nShift + wheel  Zoom timeline\nCtrl + wheel  Scroll layers\nMiddle drag  Pan', 12));
		panel = new FlxSpriteGroup();
		addUI(panel);
		selectedLabel = text(x, 50, 218, '', 16);
		addUI(selectedLabel, panel);
		numberField(panel, x, 79, 'Time (ms)', 1, 0, songLength, 3, c -> c.time, (c, v) -> c.time = v);
		numberField(panel, x, 107, 'Duration (steps)', 0.5, 0, 9999, 2, c -> c.value.duration, (c, v) -> c.value.duration = v);

		focusOnly = new FlxSpriteGroup();
		zoomOnly = new FlxSpriteGroup();
		addUI(focusOnly, panel);
		addUI(zoomOnly, panel);
		numberField(focusOnly, x, 163, 'X / offset', 10, -99999, 99999, 2, c -> c.value.x, (c, v) -> c.value.x = v);
		numberField(focusOnly, x, 191, 'Y / offset', 10, -99999, 99999, 2, c -> c.value.y, (c, v) -> c.value.y = v);
		numberField(zoomOnly, x, 163, 'Zoom', 0.05, 0.01, 20, 3, c -> c.value.zoom, (c, v) -> c.value.zoom = v);
		eventZoom = new PsychUISlider(x + 10, 204, value ->
		{
			if (selection.length != 1 || selection[0].value.zoom == value)
				return;
			if (zoomUndo == null)
				zoomUndo = snapshot();
			changeSelected(c -> c.value.zoom = value, false);
		}, 1, 0.1, 3, 195);
		eventZoom.minText.visible = eventZoom.maxText.visible = eventZoom.valueText.visible = false;
		addUI(eventZoom, zoomOnly);
		properties.push(c -> eventZoom.value = FlxMath.bound(c.value.zoom, 0.1, 3));
		choiceField(panel, x, 251, 'Direction', _ -> CameraCue.directions, c -> c.value.direction, (c, v) -> c.value.direction = v);
		choiceField(panel, x, 223, 'Easing', c -> c.name == CameraCue.FOCUS ? CameraCue.eases : CameraCue.eases.filter(ease -> ease != 'classic'),
			c -> c.value.ease, (c, v) -> c.value.ease = v);
		choiceField(focusOnly, x, 135, 'Target', _ -> CameraCue.targets, c -> c.value.target, (c, v) -> c.value.target = v);
		choiceField(zoomOnly, x, 135, 'Zoom mode', _ -> CameraCue.modes, c -> c.value.mode, (c, v) -> c.value.mode = v);
	}

	function numberField(group:FlxSpriteGroup, x:Int, y:Int, title:String, step:Float, min:Float, max:Float, decimals:Int,
			read:CameraEditorClip->Float, write:(CameraEditorClip, Float)->Void)
	{
		addUI(text(x, y, 111, title, 12), group);
		var input = new PsychUINumericStepper(x + 110, y + 2, step, min, min, max, decimals, 67);
		input.onValueChange = function()
		{
			if (selection.length == 1 && input.value != read(selection[0]))
				changeSelected(c -> write(c, input.value));
		};
		addUI(input, group);
		numberInputs.push({input: input, group: group});
		properties.push(c -> input.value = read(c));
	}

	function choiceField(group:FlxSpriteGroup, x:Int, y:Int, title:String, choices:CameraEditorClip->Array<String>,
			read:CameraEditorClip->String, write:(CameraEditorClip, String)->Void)
	{
		addUI(text(x, y, 89, title, 12), group);
		var input:PsychUIDropDownMenu = null;
		input = new PsychUIDropDownMenu(x + 91, y, [], (_, value) ->
		{
			if (selection.length == 1 && value != read(selection[0]))
				changeSelected(c -> write(c, value));
			if (PsychUIInputText.focusOn == input)
				PsychUIInputText.focusOn = null;
		}, 132, 6);
		addUI(input, group);
		properties.push(c ->
		{
			var options = choices(c);
			if (input.list.join(',') != options.join(','))
				input.list = options.copy();
			input.selectedLabel = read(c);
		});
	}

	function makeAddMenu()
	{
		addMenu = new FlxSpriteGroup();
		addUI(rect(0, 0, 130, 58, 0xFF202B42), addMenu);
		addUI(new PsychUIButton(4, 4, 'Focus Camera', () -> addClip(CameraCue.FOCUS), 122, 23), addMenu);
		addUI(new PsychUIButton(4, 31, 'Zoom Camera', () -> addClip(CameraCue.ZOOM), 122, 23), addMenu);
		addMenu.visible = addMenu.active = false;
		addUI(addMenu);
	}

	function changeSelected(change:CameraEditorClip->Void, ?record:Bool = true)
	{
		if (selection.length != 1)
			return;
		var clip = selection[0];
		if (record)
			remember();
		change(clip);
		invalidate();
		if (!FlxG.sound.music.playing)
			seek(clip.time + eventLength(clip));
	}

	function addClip(name:String)
	{
		remember();
		var clip:CameraEditorClip = {time: menuTime, layer: menuLayer, name: name, value: CameraCue.defaults(name), order: order++};
		clips.push(clip);
		selection = [clip];
		showMenu(false);
		seek(clip.time);
		invalidate();
	}

	function showMenu(visible:Bool)
		addMenu.visible = addMenu.active = visible;

	function canvas():FlxSprite
	{
		var sprite = new FlxSprite().makeGraphic(FlxG.width, FlxG.height, FlxColor.TRANSPARENT, true);
		return addUI(sprite);
	}

	function addUI<T:FlxSprite>(sprite:T, ?group:FlxSpriteGroup):T
	{
		sprite.cameras = [uiCamera];
		(group == null ? ui : group).add(sprite);
		return sprite;
	}

	function rect(x:Float, y:Float, width:Int, height:Int, color:FlxColor):FlxSprite
		return new FlxSprite(x, y).makeGraphic(width, height, color);

	function text(x:Float, y:Float, width:Int, value:String, size:Int):FlxText
		return new FlxText(x, y, width, value, size);

	function button(x:Int, y:Int, width:Int, label:String, click:Void->Void):PsychUIButton
	{
		return addUI(new PsychUIButton(x, y, label, click, width, 25));
	}

	function snapshot():CameraEditorSnapshot
		return {clips: [for (clip in clips) copyClip(clip)], layers: layerCount};

	function copyClip(clip:CameraEditorClip):CameraEditorClip
		return {time: clip.time, name: clip.name, layer: clip.layer, order: clip.order, value: Reflect.copy(clip.value)};

	function remember(?state:CameraEditorSnapshot)
	{
		undoStack.push(state ?? snapshot());
		if (undoStack.length > 80)
			undoStack.shift();
		redoStack.resize(0);
	}

	function restore(from:Array<CameraEditorSnapshot>, to:Array<CameraEditorSnapshot>)
	{
		if (from.length == 0)
			return;
		to.push(snapshot());
		var previous = from.pop();
		clips = previous.clips;
		layerCount = previous.layers;
		scrollLayers(firstLayer);
		selection = [];
		invalidate();
	}

	function invalidate()
	{
		selectionDirty = sceneDirty = timelineDirty = true;
	}

	function trackWidth():Float
		return FlxG.width - TRACK_X;

	function scale():Float
		return trackWidth() * magnification / songLength;

	function timeAt(x:Float):Float
		return origin + (x - TRACK_X) / scale();

	function screenAt(time:Float):Float
		return TRACK_X + (time - origin) * scale();

	function setOrigin(value:Float)
	{
		origin = FlxMath.bound(value, 0, songLength * (1 - 1 / magnification));
		timelineDirty = true;
	}

	function centerTimeline(time:Float)
		setOrigin(time - songLength / magnification / 2);

	function zoomTimeline(value:Float, anchor:Float)
	{
		var time = timeAt(anchor);
		magnification = FlxMath.bound(value, 1, 64);
		timeZoom.value = magnification;
		setOrigin(time - (anchor - TRACK_X) / scale());
	}

	function visibleLayers():Int
		return Std.int(Math.max(1, Math.floor((FlxG.height - FOOTER - timelineTop - RULER) / LANE_HEIGHT)));

	function scrollLayers(layer:Int)
	{
		firstLayer = Std.int(FlxMath.bound(layer, 0, Math.max(0, layerCount - visibleLayers())));
		timelineDirty = true;
	}

	function layerAt(y:Float):Int
		return firstLayer + Math.floor((y - timelineTop - RULER) / LANE_HEIGHT);

	function laneY(layer:Int):Float
		return timelineTop + RULER + (layer - firstLayer) * LANE_HEIGHT;

	function stepMs(time:Float):Float
		return CameraCue.stepLength(song.bpm, time);

	function eventLength(clip:CameraEditorClip):Float
		return CameraCue.durationMs(clip.value, stepMs(clip.time));

	function snapTime(raw:Float):Float
	{
		var time = FlxMath.bound(raw, 0, songLength);
		if (snap)
			time = Conductor.beatToSeconds(Math.round(Conductor.getStep(time)) / 4);
		return FlxMath.bound(time, 0, songLength);
	}

	function clipRight(clip:CameraEditorClip):Float
		return screenAt(clip.time) + Math.max(10, eventLength(clip) * scale());

	function seek(time:Float)
	{
		playSong(false);
		playhead = FlxMath.bound(time, 0, songLength);
		FlxG.sound.music.time = playhead;
		timelineDirty = true;
	}

	function togglePlayback()
	{
		if (!FlxG.sound.music.playing && playhead >= songLength)
			seek(0);
		playSong(!FlxG.sound.music.playing);
	}

	function finish(apply:Bool)
	{
		if (didFinish)
			return;
		didFinish = true;
		PsychUIInputText.focusOn = null;
		playSong(false);
		var data = apply && Json.stringify(clips) != initialSnapshot ? buildEvents() : null;
		onFinish(data, playhead);
		close();
	}

	function buildEvents():Array<Dynamic>
	{
		var entries = original.copy();
		for (clip in clips)
			entries.push({time: clip.time, order: clip.order, data: [clip.name, Json.stringify(clip.value), Std.string(clip.layer)]});
		haxe.ds.ArraySort.sort(entries, (a, b) -> a.time == b.time ? a.order - b.order : CameraEditorScene.compareTime(a.time, b.time));
		var groups:Array<Dynamic> = [];
		var row:Array<Array<Dynamic>> = null;
		var last = Math.NaN;
		for (entry in entries)
		{
			if (row == null || entry.time != last)
			{
				last = entry.time;
				row = [];
				groups.push([last, row]);
			}
			row.push(entry.data);
		}
		return groups;
	}

	override function update(elapsed:Float)
	{
		var menuWasOpen = addMenu != null && addMenu.visible;
		super.update(elapsed);
		if (didFinish || handleEscape() || scene == null)
			return;

		if (zoomUndo != null && !eventZoom.movingHandle)
		{
			remember(zoomUndo);
			zoomUndo = null;
		}
		if (audioEnded)
		{
			audioEnded = false;
			seek(songLength);
		}
		if (FlxG.sound.music.playing)
		{
			playhead = FlxMath.bound(FlxG.sound.music.time, 0, songLength);
			if (screenAt(playhead) >= FlxG.width - 3 || playhead < origin)
				setOrigin(playhead - songLength / magnification * 0.08);
			timelineDirty = true;
		}

		var field = PsychUIInputText.focusOn;
		if (field != null && (!field.exists || !field.visible || !field.active))
			PsychUIInputText.focusOn = null;
		if (PsychUIInputText.focusOn == null)
			handleKeys();

		// A context-menu click can create a clip and close the menu in super.update().
		if (!menuWasOpen || addMenu.visible)
			handlePointer();
		refresh();
		hadTextFocus = PsychUIInputText.focusOn != null;
	}

	function handleEscape():Bool
	{
		if (!FlxG.keys.justPressed.ESCAPE)
			return false;
		if (PsychUIInputText.focusOn != null || hadTextFocus)
			PsychUIInputText.focusOn = null;
		else if (addMenu != null && addMenu.visible)
			showMenu(false);
		else
		{
			finish(false);
			return true;
		}
		hadTextFocus = false;
		return false;
	}

	function handleKeys():Void
	{
		var keys = FlxG.keys;
		if (drag != '' || eventZoom.movingHandle)
			return;
		if (keys.justPressed.SPACE)
			togglePlayback();
		if (keys.pressed.CONTROL)
		{
			if (keys.justPressed.Z)
				restore(keys.pressed.SHIFT ? redoStack : undoStack, keys.pressed.SHIFT ? undoStack : redoStack);
			if (keys.justPressed.Y)
				restore(redoStack, undoStack);
			if (keys.justPressed.C)
			{
				clipboard = [for (clip in selection) copyClip(clip)];
				haxe.ds.ArraySort.sort(clipboard, (a, b) -> a.order - b.order);
			}
			if (keys.justPressed.V && clipboard.length > 0)
				paste();
			if (keys.justPressed.A)
			{
				selection = clips.copy();
				invalidate();
			}
		}
		if (keys.justPressed.DELETE && selection.length > 0)
		{
			remember();
			clips = clips.filter(clip -> !selection.contains(clip));
			selection = [];
			invalidate();
		}
		if (keys.justPressed.LEFT || keys.justPressed.RIGHT)
		{
			var direction = keys.justPressed.LEFT ? -1 : 1;
			var step = Math.round(Conductor.getStep(playhead)) + direction;
			seek(Conductor.beatToSeconds(step / 4));
			if (screenAt(playhead) < TRACK_X || screenAt(playhead) > FlxG.width)
				centerTimeline(playhead);
		}
	}

	function paste()
	{
		remember();
		var first = clipboard[0].time;
		for (clip in clipboard)
			first = Math.min(first, clip.time);
		var start = snapTime(playhead);
		selection = [];
		for (source in clipboard)
		{
			if (start + source.time - first > songLength)
				continue;
			var clip = copyClip(source);
			clip.time = start + source.time - first;
			clip.order = order++;
			clips.push(clip);
			selection.push(clip);
		}
		invalidate();
	}

	function handlePointer()
	{
		var mouse = FlxG.mouse;
		var position = mouse.getPositionInCameraView(uiCamera);
		var x = position.x;
		var y = position.y;
		position.put();

		if (addMenu.visible)
		{
			if (mouse.justPressed && (x < addMenu.x || x >= addMenu.x + 130 || y < addMenu.y || y >= addMenu.y + 58))
				showMenu(false);
			return;
		}

		if (drag != '')
		{
			continueDrag(x, y);
			return;
		}

		if (eventZoom.movingHandle || timeZoom.movingHandle)
			return;

		if (mouse.wheel != 0 && x >= viewportWidth && y > HEADER && y < timelineTop && PsychUIInputText.focusOn == null)
		{
			for (field in numberInputs)
			{
				var input = field.input;
				if (field.group.active && input.active && mouse.overlaps(input, uiCamera))
				{
					var old = input.value;
					input.value += input.step * mouse.wheel;
					if (input.value != old)
						input.onValueChange();
					break;
				}
			}
		}
		if (y >= HEADER && y < timelineTop - 4 && x < viewportWidth)
		{
			if (mouse.wheel != 0)
				viewZoom = FlxMath.bound(viewZoom * Math.pow(1.12, mouse.wheel), 0.06, 4);
			if (mouse.justPressedMiddle && !relative)
			{
				panX = viewX;
				panY = viewY;
				beginDrag('stage', x, y);
			}
		}

		if (mouse.justPressed && y >= timelineTop - 4 && y < timelineTop + 4)
		{
			beginDrag('split', x, y);
			return;
		}
		if (y < timelineTop || y >= FlxG.height - FOOTER)
			return;

		if (mouse.wheel != 0)
		{
			if (FlxG.keys.pressed.SHIFT)
				zoomTimeline(magnification * Math.pow(1.25, mouse.wheel), Math.max(TRACK_X, x));
			else if (FlxG.keys.pressed.CONTROL)
				scrollLayers(firstLayer - mouse.wheel);
			else
				setOrigin(origin - mouse.wheel * songLength / magnification * 0.1);
		}
		if (mouse.justPressedMiddle)
		{
			panX = origin;
			panY = firstLayer;
			beginDrag('pan', x, y);
		}
		if (x < TRACK_X)
			return;

		if (y < timelineTop + RULER)
		{
			if (mouse.justPressed && (x < timeZoom.x - 8 || y > timeZoom.y + 10))
			{
				beginDrag('scrub', x, y);
				seek(timeAt(x));
			}
			return;
		}

		var layer = layerAt(y);
		if (layer >= layerCount || layer >= firstLayer + visibleLayers())
			return;
		if (mouse.justPressedRight)
		{
			menuTime = snapTime(timeAt(x));
			menuLayer = layer;
			addMenu.setPosition(Math.min(x, FlxG.width - 132), Math.min(y, FlxG.height - 60));
			showMenu(true);
		}
		if (!mouse.justPressed)
			return;

		var hit = hitClip(x, layer);
		if (hit == null)
		{
			if (!FlxG.keys.pressed.SHIFT)
				selection = [];
			beginDrag('box', x, y);
			invalidate();
			return;
		}

		if (FlxG.keys.pressed.SHIFT && selection.contains(hit))
		{
			selection.remove(hit);
			invalidate();
			return;
		}
		if (!selection.contains(hit))
		{
			if (!FlxG.keys.pressed.SHIFT)
				selection = [];
			selection.push(hit);
		}

		pendingUndo = snapshot();
		moveStart = [for (clip in selection) {clip: clip, time: clip.time, layer: clip.layer}];
		var edge = clipRight(hit);
		if (edge - x < 6 && hit.value.ease != 'classic' && hit.value.ease != 'instant')
		{
			resizeClip = hit;
			resizeEnd = hit.time + eventLength(hit);
			beginDrag('resize', x, y);
		}
		else
			beginDrag('move', x, y);
		if (!FlxG.sound.music.playing)
			seek(hit.time);
		invalidate();
	}

	function hitClip(x:Float, layer:Int):CameraEditorClip
	{
		var best:CameraEditorClip = null;
		for (clip in clips)
		{
			if (clip.layer == layer && x >= screenAt(clip.time) && x <= clipRight(clip) && (best == null || clip.order > best.order))
				best = clip;
		}
		return best;
	}

	function beginDrag(action:String, x:Float, y:Float)
	{
		drag = action;
		dragX = x;
		dragY = y;
	}

	function continueDrag(x:Float, y:Float)
	{
		var mouse = FlxG.mouse;
		var middle = drag == 'pan' || drag == 'stage';
		if ((middle && !mouse.pressedMiddle) || (!middle && !mouse.pressed))
		{
			if (drag == 'box' && (Math.abs(x - dragX) > 3 || Math.abs(y - dragY) > 3))
				selectBox(x, y);
			if (pendingUndo != null && Json.stringify(pendingUndo) != Json.stringify(snapshot()))
				remember(pendingUndo);
			pendingUndo = null;
			drag = '';
			invalidate();
			return;
		}

		switch (drag)
		{
			case 'scrub':
				seek(timeAt(x));
			case 'split':
				setTimelineTop(Std.int(FlxMath.bound(y, 460, FlxG.height - 140)));
			case 'pan':
				setOrigin(panX - (x - dragX) / scale());
				scrollLayers(Std.int(panY - Math.round((y - dragY) / LANE_HEIGHT)));
			case 'stage':
				viewX = panX - (x - dragX) / viewZoom;
				viewY = panY - (y - dragY) / viewZoom;
			case 'move':
				if (x != dragX || y != dragY || FlxG.mouse.justMoved)
					moveClips(x, y);
			case 'resize':
				if (FlxG.mouse.justMoved)
				{
					var end = resizeEnd + (x - dragX) / scale();
					var duration = (end - resizeClip.time) / stepMs(resizeClip.time);
					resizeClip.value.duration = Math.max(0, snap ? Math.round(duration) : duration);
					invalidate();
				}
			case 'box':
				timelineDirty = true;
		}
	}

	function moveClips(x:Float, y:Float)
	{
		var anchor = moveStart[0];
		var delta = snapTime(anchor.time + (x - dragX) / scale()) - anchor.time;
		var laneDelta = layerAt(y) - layerAt(dragY);
		for (item in moveStart)
		{
			delta = FlxMath.bound(delta, -item.time, songLength - item.time);
			laneDelta = Std.int(FlxMath.bound(laneDelta, -item.layer, layerCount - 1 - item.layer));
		}
		for (item in moveStart)
		{
			item.clip.time = item.time + delta;
			item.clip.layer = item.layer + laneDelta;
		}
		invalidate();
	}

	function selectBox(x:Float, y:Float)
	{
		var minX = Math.min(x, dragX);
		var maxX = Math.max(x, dragX);
		var minY = Math.min(y, dragY);
		var maxY = Math.max(y, dragY);
		for (clip in clips)
		{
			var top = laneY(clip.layer);
			if (clip.layer >= firstLayer && clip.layer < firstLayer + visibleLayers() && maxX >= screenAt(clip.time)
				&& minX <= clipRight(clip) && maxY >= top && minY <= top + LANE_HEIGHT && !selection.contains(clip))
				selection.push(clip);
		}
	}

	function setTimelineTop(y:Int)
	{
		timelineTop = y;
		stageCamera.height = y - HEADER;
		layerButton.y = y + 4;
		timeZoom.y = y + 8;
		timelineZoomLabel.y = y + 1;
		scrollLayers(firstLayer);
	}

	function refresh()
	{
		if (selectionDirty)
		{
			selectionDirty = false;
			var single = selection.length == 1;
			selectedLabel.text = single ? CameraCue.title(selection[0].name) : selection.length == 0 ? 'Properties' : '${selection.length} events selected';
			for (member in panel.members)
			{
				if (member == null || member == selectedLabel || member == focusOnly || member == zoomOnly)
					continue;
				member.visible = member.active = single;
			}
			focusOnly.visible = focusOnly.active = single && selection[0].name == CameraCue.FOCUS;
			zoomOnly.visible = zoomOnly.active = single && selection[0].name == CameraCue.ZOOM;
			if (single)
				for (set in properties)
					set(selection[0]);
		}
		if (sceneDirty)
		{
			sceneDirty = false;
			scene.rebuild(clips, legacy);
		}
		if (lastAnimationTime != playhead)
		{
			scene.poseAt(playhead);
			lastAnimationTime = playhead;
		}
		drawFrame();
		if (timelineDirty)
			drawTimeline();
		playButton.label = FlxG.sound.music.playing ? 'Pause' : 'Play';
		clock.text = Std.string(FlxMath.roundDecimal(playhead / 1000, 2)) + ' / ' + Std.string(FlxMath.roundDecimal(songLength / 1000, 2)) + ' s';
	}

	function fill(sprite:FlxSprite, x:Float, y:Float, width:Float, height:Float, color:FlxColor)
	{
		if (width <= 0 || height <= 0)
			return;
		overlayRect.setTo(Math.round(x), Math.round(y), Math.ceil(width), Math.ceil(height));
		sprite.pixels.fillRect(overlayRect, color);
	}

	function stroke(sprite:FlxSprite, x:Float, y:Float, width:Float, height:Float, color:FlxColor)
	{
		fill(sprite, x, y, width, 1, color);
		fill(sprite, x, y + height - 1, width, 1, color);
		fill(sprite, x, y, 1, height, color);
		fill(sprite, x + width - 1, y, 1, height, color);
	}

	function drawFrame()
	{
		var point = scene.focusAt(playhead);
		var zoom = scene.zoomAt(playhead);
		var centerX = relative ? point.x : viewX;
		var centerY = relative ? point.y : viewY;
		var renderZoom = relative ? zoom * viewZoom : viewZoom;
		var width = FlxG.width * renderZoom / zoom;
		var height = FlxG.height * renderZoom / zoom;
		var x = viewportWidth / 2 + (point.x - centerX) * renderZoom - width / 2;
		var y = HEADER + stageCamera.height / 2 + (point.y - centerY) * renderZoom - height / 2;
		var key = '$centerX,$centerY,$renderZoom,$x,$y,$width,$height,$timelineTop,$darkness,$widescreen';
		if (key == lastFrameKey)
			return;
		lastFrameKey = key;
		stageCamera.zoom = renderZoom;
		stageCamera.scroll.set(centerX - stageCamera.width / 2, centerY - stageCamera.height / 2);

		var right = x + width;
		var bottom = y + height;
		var clampedX = FlxMath.bound(x, 0, viewportWidth);
		var clampedY = FlxMath.bound(y, HEADER, timelineTop);
		var clampedRight = FlxMath.bound(right, 0, viewportWidth);
		var clampedBottom = FlxMath.bound(bottom, HEADER, timelineTop);

		overlay.pixels.lock();
		fill(overlay, 0, 0, FlxG.width, FlxG.height, FlxColor.TRANSPARENT);
		if (darkness > 0)
		{
			var dark:FlxColor = FlxColor.fromRGB(0, 8, 22, Math.round(darkness * 255));
			fill(overlay, 0, HEADER, viewportWidth, clampedY - HEADER, dark);
			fill(overlay, 0, clampedBottom, viewportWidth, timelineTop - clampedBottom, dark);
			fill(overlay, 0, clampedY, clampedX, clampedBottom - clampedY, dark);
			fill(overlay, clampedRight, clampedY, viewportWidth - clampedRight, clampedBottom - clampedY, dark);
		}
		stroke(overlay, x, y, width, height, 0xFF76E7FF);
		if (widescreen)
		{
			var wideWidth = height * 20 / 9;
			stroke(overlay, x + (width - wideWidth) / 2, y, wideWidth, height, 0xFFAE96F4);
		}
		fill(overlay, viewportWidth, HEADER, FlxG.width - viewportWidth, timelineTop - HEADER, 0xFF202B42);
		overlay.pixels.unlock();
		overlay.dirty = true;
	}

	function drawTimeline()
	{
		timelineDirty = false;
		timeline.pixels.lock();
		fill(timeline, 0, 0, FlxG.width, FlxG.height, FlxColor.TRANSPARENT);
		fill(timeline, 0, timelineTop - 4, FlxG.width, 4, 0xFF4D5E7B);
		fill(timeline, 0, timelineTop, FlxG.width, FlxG.height - timelineTop, 0xFF151E30);
		fill(timeline, TRACK_X, timelineTop, trackWidth(), RULER, 0xFF24314A);
		var laneCount = visibleLayers();
		for (i => label in laneLabels)
		{
			var layer = firstLayer + i;
			label.visible = i < laneCount && layer < layerCount;
			if (label.visible)
			{
				var y = laneY(layer);
				fill(timeline, 0, y, FlxG.width, LANE_HEIGHT - 1, i % 2 == 0 ? 0xFF27334A : 0xFF202C42);
				fill(timeline, TRACK_X - 1, y, 1, LANE_HEIGHT - 1, 0xFF425273);
				label.y = y + 5;
				label.text = layer == 0 ? 'Default' : 'Layer ' + (layer + 1);
			}
		}

		var guideStart = Math.ceil(Conductor.getStep(origin));
		var guideEnd = Math.floor(Conductor.getStep(timeAt(FlxG.width)));
		var stride = guideEnd - guideStart <= 240 ? 1 : 4;
		if (guideEnd - guideStart <= 960)
		{
			var step = Std.int(Math.ceil(guideStart / stride)) * stride;
			while (step <= guideEnd)
			{
				var x = screenAt(Conductor.beatToSeconds(step / 4));
				var beat = step % 4 == 0;
				fill(timeline, x, timelineTop + (beat ? 17 : 24), 1, beat ? 15 : 8, beat ? 0xFFA1B0C8 : 0xFF677791);
				step += stride;
			}
		}

		var lastLabelX:Float = -100;
		var used = 0;
		for (index in 0...Std.int(Math.min(sections.length, song.notes.length)))
		{
			var x = screenAt(sections[index]);
			if (x < TRACK_X || x > FlxG.width)
				continue;
			fill(timeline, x, timelineTop + 17, 1, RULER - 17 + laneCount * LANE_HEIGHT, 0xFF405373);
			if (x - lastLabelX >= 38 && used < rulerLabels.length && x < timelineZoomLabel.x - 28)
			{
				var label = rulerLabels[used++];
				label.x = x + 3;
				label.y = timelineTop + 2;
				label.text = Std.string(index + 1);
				label.visible = true;
				lastLabelX = x;
			}
		}
		for (i in used...rulerLabels.length)
			rulerLabels[i].visible = false;

		for (clip in clips)
		{
			var x = Math.max(TRACK_X, screenAt(clip.time));
			var right = Math.min(FlxG.width, clipRight(clip));
			if (clip.layer < firstLayer || clip.layer >= firstLayer + laneCount || right <= x)
				continue;
			var y = laneY(clip.layer) + 4;
			fill(timeline, x, y, right - x, LANE_HEIGHT - 8, clip.name == CameraCue.FOCUS ? 0xFF30ADA8 : 0xFF9A76DB);
			if (selection.contains(clip))
				stroke(timeline, x, y, right - x, LANE_HEIGHT - 8, FlxColor.WHITE);
			if (eventLength(clip) > 0 && right - x > 10)
				fill(timeline, right - 4, y + 4, 2, LANE_HEIGHT - 16, 0xC4FFFFFF);
		}

		var playX = screenAt(playhead);
		if (playX >= TRACK_X && playX <= FlxG.width)
		{
			fill(timeline, playX, timelineTop + 15, 1, FlxG.height - FOOTER - timelineTop - 15, 0xFF67D5FF);
			fill(timeline, playX - 3, timelineTop + 15, 7, 5, 0xFF67D5FF);
		}
		if (drag == 'box')
		{
			var mouse = FlxG.mouse.getPositionInCameraView(uiCamera);
			var x = Math.max(TRACK_X, Math.min(dragX, mouse.x));
			var y = Math.max(timelineTop + RULER, Math.min(dragY, mouse.y));
			var width = Math.min(FlxG.width, Math.max(dragX, mouse.x)) - x;
			var height = Math.min(FlxG.height - FOOTER, Math.max(dragY, mouse.y)) - y;
			mouse.put();
			if (width > 0 && height > 0)
				stroke(timeline, x, y, width, height, 0xFF67D5FF);
		}
		fill(timeline, 10, FlxG.height - 15, 10, 10, 0xFF30ADA8);
		fill(timeline, 116, FlxG.height - 15, 10, 10, 0xFF9A76DB);
		timeline.pixels.unlock();
		timeline.dirty = true;
	}

	override function destroy()
	{
		PsychUIInputText.focusOn = null;
		if (music != null)
			music.onComplete = savedComplete;
		super.destroy();
		if (stageCamera != null)
			FlxG.cameras.remove(stageCamera, true);
		if (uiCamera != null)
			FlxG.cameras.remove(uiCamera, true);
	}
}
