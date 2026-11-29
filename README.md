# Best Face

Best Face makes one group photo from a few shots of the same moment. It looks at every face, keeps the picture where the group looks best, and swaps in any face that is smiling more with eyes open in another shot.

Everything happens on the iPhone or iPad. The app does not use an account, the internet, or a paid service. The pictures you pick are never edited. Saving adds a new photo to your library.

## What you need

- A Mac with Xcode 27.1 or later. That version includes the tools for iPhone Duo, Apple's foldable iPhone. An older Xcode will not build this project.
- An iPhone or iPad with iOS 17 or later, or an iPhone Duo.
- A cable, unless you already run apps on that device over Wi-Fi.
- Your Apple ID signed in to Xcode. A free Apple ID is enough to run the app on your own phone.

## Open the project

1. Install Xcode from the Mac App Store if it is not already installed. Open Xcode once and let it finish installing the extra pieces it asks for.
2. Double-click `BestFace.xcodeproj` in this folder. Do not open the `BestFaceCore` folder. That folder is only the scoring code.
3. Wait until the spinning icon at the top of Xcode stops.

## Set your signing team

Xcode has to stamp the app with your Apple ID before it can run on a phone.

1. In the left sidebar, click the blue Best Face project icon at the top.
2. Under TARGETS, click **Best Face** (not BestFaceTests).
3. Open the **Signing & Capabilities** tab.
4. Check **Automatically manage signing**.
5. Open the **Team** menu and choose your name. If the menu is empty, choose **Add an Account…** and sign in with your Apple ID.
6. If Xcode says the bundle identifier is already in use, change the Bundle Identifier to something only you would use, such as `com.yourname.bestface`.

## Run it on your iPhone or iPad

1. Plug the device in. If it asks you to Trust This Computer, tap Trust and enter the device passcode.
2. At the top of Xcode, next to the Best Face name, open the device menu and choose your iPhone or iPad. A simulator also works, but it does not have your photo library unless you add pictures to it.
3. Press the Run button, the triangle at the top left, or press Command-R.
4. The first time, the device may say the developer is not trusted. On the device, open Settings, then General, then VPN & Device Management. Tap your Apple ID and tap Trust. Then press Run in Xcode again.

## Use the app

1. Tap **Choose Photos** and pick 2 to 10 pictures of the same people. A burst, or a few frames you shot by hand, works best.
2. Tap **Make the Photo**. The first time can take a little while. The phone is doing all of the work itself.
3. **After** is the blended picture. **Before** is the best single original, with no faces swapped.
4. Tap a face to see its smile and eye scores in each shot. Tap another thumbnail to use that version. **Use best faces** puts the automatic choices back.
5. Tap **Save**. A new photo is added to your library. The shots you picked stay as they were.

The score is the weaker of the smile and the open eyes. A big smile with shut eyes does not win.

## iPhone, iPad, and iPhone Duo

This is one app for every iPhone size, for iPad, and for iPhone Duo. It does not assume a particular model or a fixed screen size. It reads the space it actually has, including when you rotate, when you drag an iPad split view, or when a window changes size.

- **Folded**, on the outer screen, it uses a phone layout: the picture on top and the faces underneath.
- **Unfolded**, on the large, nearly square inner screen, the other shots and the face scores sit beside the picture.
- **Partly open**, the picture and the scores stay on opposite sides of the hinge, so neither one sits on the fold. A book-like fold puts them side by side. A laptop-like fold puts the picture above and the scores below.
- Opening or closing the phone while a picture is on screen moves the layout with the hinge. The photo, the scores, and the faces you picked stay put.
- On iPad, a wide window uses the side-by-side layout. A narrow Split View stacks them, the same way a phone does.

iPhone Duo's hinge is read with Apple's reserved-region layout tools, which are part of the iOS 27.1 SDK. Those tools report a fold only while the phone is partly open. When the phone is flat — fully open or fully closed — and on iOS 17 through iOS 26, the app uses the window size and the size class instead. There is no separate "this is a foldable" switch in the public SDK, and the app does not guess from a list of device names.

You can try the shapes in Xcode without the phone. Product, then Destination, includes the iOS simulator and, in Xcode 27.1, the iPhone Duo simulator. The resizable iPhone simulator and iPhone Mirroring on macOS 27 are also useful for odd sizes.

## Run the tests

In Xcode, choose Product, then Test, or press Command-U. The tests check how a face is scored and which photo is chosen as the starting picture. They also check that the same person is matched across shots, and that the layout leaves room for a hinge. They do not need your photo library.

## Limits of this version

- The blended photo is built at up to 2,400 pixels on the long side, so it stays sharp on a phone without running out of memory. It is not a full-resolution export of the original file.
- The shots should be the same moment, from nearly the same place. A burst or a small handheld series works best. Photos from very different angles will not line up.
- Everyone you want in the finished picture needs to be visible in the photo the app starts from. A face that appears only in another shot is not pasted onto an empty background.
- Very small, covered, or turned-away faces can be missed. At most 12 faces per photo are used.
- If the light changes a lot between shots, a swapped face can look a little different from the head around it. The edge is feathered to soften that.
- The saved photo is a new JPEG. It does not replace the original, and it does not copy location information.
